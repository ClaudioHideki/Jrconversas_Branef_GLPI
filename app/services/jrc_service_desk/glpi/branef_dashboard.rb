# frozen_string_literal: true

# One row per GLPI ticket, including those without a JRC conversation.
# Never infer an attendance from a contact, a title or the current assignee.
class JrcServiceDesk::Glpi::BranefDashboard
  History = JrcServiceDesk::Glpi::HistoricalSentiment

  def initialize(access)
    @access = access.ready!
    @account = access.context.account
    @connection = access.connection
    raise Pundit::NotAuthorizedError unless JrcServiceDesk::BranefAttendance.enabled_for_account?(@account.id) &&
                                            access.context.administrator? && access.all_tickets? && @connection.primary_source?

    @zone = Time.find_zone!(@connection.timezone)
  end

  def bot_report
    report = JrcServiceDesk::Glpi::BranefBotReport.new(@account).call
    tickets = report[:items].filter_map { |row| row[:ticket] }.uniq
    return report if tickets.empty?

    # Reuse the operator's authorized snapshot, never fetch one GLPI record per protocol.
    data = JrcServiceDesk::Glpi::Overview.new.selection(access: @access, filters: {})
    queues = data.scope.where(remote_id: tickets).pluck(:remote_id, :payload).to_h do |id, payload|
      [id.to_s, Array(History.source_label(payload['group'])).uniq]
    end
    report[:items].each do |row|
      next unless row[:ticket]

      key = row[:ticket].to_s
      row.merge!(queues: queues[key], indexed: queues.key?(key))
    end
    report.merge(state: data.coverage[:state], collected_at: data.coverage[:collected_at])
  end

  def call
    data = JrcServiceDesk::Glpi::Overview.new.selection(access: @access, filters: {})
    @names = History.operator_names(@access, @connection.user_mappings.pluck('glpi_user_id'))
    rows = []
    data.scope.find_in_batches(batch_size: 500) do |batch|
      ids = batch.map(&:remote_id)
      cycles = attendances(ids)
      surveys = responses(cycles.values)
      analyses = latest_analyses(ids)
      batch.each do |ticket|
        cycle = cycles[ticket.remote_id]
        record = project(ticket)
        record.merge!(attendance_fields(cycle, surveys[cycle.id])) if cycle
        analysis = analyses[[ticket.remote_id, ticket.entity_id]]
        record.merge!(analysis_fields(analysis, ticket.payload)) if analysis
        rows << record
      end
    end
    { items: rows, state: data.coverage[:state], collected_at: data.coverage[:collected_at] || data.observed_at,
      coverage: data.coverage.slice(:observed, :indexed), rubric_enabled: ENV['BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID'] == @account.id.to_s }
  end

  # Analyze only the selected protocol, never the entire permanent conversation.
  def review_context(id, protocol)
    scope = JrcServiceDesk::Glpi::Overview.new.selection(access: @access, filters: {}).scope
    snapshot = scope.find_by!(remote_id: id)
    cycle = attendances([id])[id]
    raise ArgumentError unless cycle && cycle.closed_at && cycle.last_message_id && cycle.protocol == protocol
    survey = responses([cycle])[cycle.id]
    raise ArgumentError unless survey

    reader = JrcNico::OperationalAccess.new(account: @account, user: @access.context.user).authorize!
    conversation = reader.conversation(cycle.conversation.display_id)
    raise Pundit::NotAuthorizedError unless conversation.id == cycle.conversation_id
    [snapshot, cycle, reader, conversation, survey]
  end

  def review(id, protocol)
    snapshot, cycle, reader, conversation, survey = review_context(id, protocol)
    JrcServiceDesk::Glpi::Client.new(@connection).session(read_only: true) do |client|
      ticket = JrcServiceDesk::Glpi::ResourceQuery.new.raw(access: @access, client: client, kind: 'tickets', id: id)
      raise Pundit::NotAuthorizedError unless ticket.fetch('entities_id').to_s == snapshot.entity_id.to_s
      raise Pundit::NotAuthorizedError if [1, '1', true].include?(ticket['is_deleted'])
    end
    messages = JrcServiceDesk::BranefResolution::Transcript.new(cycle).public_dialogue(limit: 101)
    member = cycle.account_user
    verified = member&.account_id == @account.id && member.user_id == survey.assigned_agent_id
    result = JrcAi::ConversationSentiment.review_dialogue(reader, conversation, messages.last(100), operator_id: verified ? member.user_id : nil)
    result.merge(verified_agent: verified, full_dialogue: messages.size <= 100 && messages.none? { |m| m.content.to_s.length > 1000 })
  end

  private

  def attendances(ids)
    conversations = @account.conversations.where(inbox_id: JrcServiceDesk::BranefAttendance.inbox_ids)
    JrcServiceDesk::BranefAttendance.where(remote_id: ids, conversation_id: conversations.select(:id), state: 'confirmed')
                                   .includes(:conversation, account_user: :user).group_by(&:remote_id)
                                   .filter_map { |id, list| [id, list.first] if list.one? }.to_h
  end

  def responses(cycles)
    lookup = cycles.index_by { |cycle| cycle.id.to_s }
    records = CsatSurveyResponse.where(account_id: @account.id, conversation_id: cycles.map(&:conversation_id)).includes(:message)
    records.filter_map do |response|
      message = response.message
      next unless message && message.account_id == @account.id && message.input_csat? && message.template?

      cycle = lookup[message.content_attributes['branef_attendance_id'].to_s]
      next unless cycle && cycle.conversation_id == message.conversation_id && cycle.conversation_id == response.conversation_id
      next unless cycle.conversation.contact_id == response.contact_id && cycle.conversation.inbox_id == message.inbox_id
      next unless cycle.protocol == message.content_attributes['branef_protocol']

      [cycle.id, response]
    end.group_by(&:first).filter_map { |id, list| [id, list.first.last] if list.one? }.to_h
  end

  def latest_analyses(ids)
    batches = JrcServiceDesk::GlpiSentimentBatch.where(account_id: @account.id, glpi_connection_id: @connection.id, account_user_id: @access.context.account_user.id,
                                                      connection_version: @connection.lock_version)
    JrcServiceDesk::GlpiSentimentItem.where(batch_id: batches.select(:id), remote_id: ids, state: 'analyzed')
                                    .order(:remote_id, :entity_id, id: :desc)
                                    .select('DISTINCT ON (remote_id, entity_id) remote_id, entity_id, result')
                                    .index_by { |row| [row.remote_id, row.entity_id] }
  end

  def moment(value)
    @zone.parse(value.to_s) if value.present?
  rescue ArgumentError, RangeError
    nil
  end

  def elapsed(first, last, unit)
    ((last - first) / unit).round(3) if first && last && last >= first
  end

  def label(value, fallback)
    Array(History.source_label(value)).join(', ').presence || fallback
  end

  def project(ticket)
    row = ticket.payload
    opened = moment(row['date'].presence || row['opened_at'])
    solved = moment(row['solvedate'].presence || row['solved_at']) if [5, 6].include?(row['status'].to_i)
    deadline = moment(row['time_to_resolve'].presence || row['solution_deadline'])
    assigned = History.assigned_label(row['assigned_user_ids'], @names)
    technicians = if assigned
                    row['assigned_user_ids'].map { |id| @names.fetch(id.to_i) }.uniq
                  else
                    Array(History.source_label(row['technician'])).compact_blank
                  end
    { id: ticket.remote_id, day: opened&.to_date&.iso8601, status: row['status'].to_i, priority: row['priority'],
      title: label(row['title'], nil), type: row['type'].to_i,
      entity_id: ticket.entity_id, entity: label(row['entity'], "Entidade ##{ticket.entity_id}"),
      category: label(row['category'], row['itilcategories_id'].to_i.positive? ? "Categoria ##{row['itilcategories_id']}" : 'Sem categoria'),
      technician: technicians.join(', ').presence, technicians: technicians,
      queue: label(row['group'], nil), days: elapsed(opened, solved, 86_400.0),
      deadline: deadline&.iso8601, solved_at: solved&.iso8601, sla_id: row['slas_id_ttr'],
      exceeded: [1, '1', true].include?(row['solution_exceeded']),
      on_time: (solved <= deadline if deadline && solved && opened && solved >= opened) }
  end

  def attendance_fields(cycle, survey)
    member = cycle.account_user
    member = nil unless member&.account_id == @account.id
    { protocol: cycle.protocol, agent_id: member&.id, agent: member&.user&.name, profile: member&.role, rating: survey&.rating,
      csat_source: (CsatSurveys::ChatReply.invitation?(survey.message) ? 'chat' : 'survey' if survey),
      agent_conflict: survey.present? && (member.nil? || member.user_id != survey.assigned_agent_id),
      attendance_day: cycle.created_at&.in_time_zone(@zone)&.to_date&.iso8601,
      closed_day: cycle.closed_at&.in_time_zone(@zone)&.to_date&.iso8601,
      conversation: cycle.conversation.display_id }
  end

  def analysis_fields(item, row)
    result = item.result || {}
    return {} if result['source_version'].blank? || result['source_version'] != row['date_mod']

    first = Array(result['author_records']).filter_map do |record|
      moment(record['occurred_at']) if record['role'] == 'operator' && record['id'].to_s.start_with?('ITILFollowup/')
    end.min
    complete = result.dig('source_window', 'omitted_records') == 0 && result.dig('period', 'scope') == 'ticket'
    { score: result.dig('quality_rubric', 'score'), sentiment: result.dig('report', 'customer_sentiment'),
      minutes: (elapsed(moment(row['date'].presence || row['opened_at']), first, 60.0) if complete), analyzed: result['analyzed_at'] }
  end
end
