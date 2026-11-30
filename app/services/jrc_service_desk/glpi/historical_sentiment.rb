# frozen_string_literal: true

# GLPI-only projection. No remote mutation and no message delivery.
class JrcServiceDesk::Glpi::HistoricalSentiment
  LIMIT = 100
  CHARACTERS = 1000
  TICKET_FIELDS = %w[id date date_mod solvedate closedate status priority time_to_own time_to_resolve slas_id_tto slas_id_ttr
                     entities_id itilcategories_id users_id_recipient].freeze

  def self.operator_names(access, ids)
    wanted = ids.compact.map(&:to_i).to_set
    mappings = access.connection.user_mappings.select { |row| wanted.include?(row.fetch('glpi_user_id').to_i) }
    return {} if mappings.empty?

    members = AccountUser.joins(:user).where(account_id: access.context.account.id, id: mappings.pluck('account_user_id'))
                         .where.not(users: { confirmed_at: nil }).pluck('account_users.id', 'users.name').to_h
    mappings.group_by { |row| row.fetch('glpi_user_id').to_i }.filter_map do |remote_id, entries|
      names = entries.filter_map { |row| members[row.fetch('account_user_id').to_i] }
      [remote_id, names.first] if names.one? && names.first.present?
    end.to_h
  end

  def self.with_author_names(rows, names)
    rows.map do |row|
      id_key = row.key?(:author_id) ? :author_id : 'author_id'
      name = names[row[id_key].to_i]
      name ? row.merge((id_key.is_a?(Symbol) ? :author_name : 'author_name') => name) : row
    end
  end

  def self.assigned_label(ids, names)
    return unless ids.present? && ids.all? { |id| names.key?(id.to_i) }

    ids.map { |id| names.fetch(id.to_i) }.join(', ')
  end

  def self.source_label(value)
    labels = Array(value)
    value if labels.any? && labels.all? { |label| label.is_a?(String) && label.match?(/\p{L}/) }
  end

  def initialize(access:, from: nil, to: nil, scope: nil, observed_until: Time.current)
    @access = access.ready!
    raise Pundit::NotAuthorizedError unless access.context.capability?(:dashboard_view)
    @zone = Time.find_zone!(access.connection.timezone)
    if scope == 'ticket'
      raise ArgumentError unless from.nil? && to.nil?

      @whole_ticket = true
      @to = observed_until.in_time_zone(@zone).change(usec: 0)
      @requested_to = @to
      return
    end
    raise ArgumentError unless scope.nil? && from.is_a?(String) && to.is_a?(String)
    @from = @zone.local(*Date.iso8601(from).to_s.split('-').map(&:to_i))
    requested_to = @zone.local(*Date.iso8601(to).to_s.split('-').map(&:to_i))
    raise ArgumentError unless @from < requested_to && requested_to <= @from + 62.days

    @to = [requested_to, observed_until.in_time_zone(@zone).change(usec: 0)].min
    raise ArgumentError unless @from < @to

    @requested_to = requested_to
  end

  # Enumerates candidates, including tickets opened before the requested period.
  # Only authorized IDs are returned; the actual public interactions are selected
  # again by analyze, so a date_mod change alone is not classified as a response.
  def candidates(client:)
    raise ArgumentError if @whole_ticket

    query = JrcServiceDesk::Glpi::ResourceQuery.new
    session = client.get('getFullSession/').fetch('session')
    visible = session.fetch('glpiactiveentities')
    visible = visible.values if visible.is_a?(Hash)
    raise JrcServiceDesk::Glpi::Error.new('invalid_response') unless visible.is_a?(Array)

    visible = visible.map { |id| JrcServiceDesk::Glpi::Identifiers.remote(id) }
    missing = @access.entity_ids - visible
    raise JrcServiceDesk::Glpi::Error.new('source_scope_incomplete', 422) if missing.any?

    ids = []
    candidate_ids(client).each do |id|
      begin
        ticket = query.raw(access: @access, client: client, kind: 'tickets', id: id)
        next if [1, '1', true].include?(ticket['is_deleted'])
        next unless timestamp(ticket.fetch('date')) < @to && timestamp(ticket.fetch('date_mod')) >= @from

        ids << JrcServiceDesk::Input.id(ticket.fetch('id'))
      rescue Pundit::NotAuthorizedError
        next
      end
    end
    { ticket_ids: ids.uniq.sort, period: period, candidate_count: ids.uniq.size, source_entity_ids: @access.entity_ids,
      scope: 'Candidates require public text in the period before analysis; date_mod alone is not an interaction.' }
  end

  # The interactive list uses the existing, scoped source projection. A recent
  # modification identifies a candidate, not proof of public text in the period.
  def candidate_page(filters:)
    data = candidate_selection(filters: filters)
    page = JrcServiceDesk::Input.id(data.query.filters.fetch('page', 1))
    size = JrcServiceDesk::Input.id(data.query.filters.fetch('per_page', 25))
    raise ArgumentError unless page <= 100_000 && size <= 100

    scope = data.scope
    items = scope.order(:remote_id).offset((page - 1) * size).limit(size).map do |snapshot|
      snapshot.payload.merge('source' => 'glpi', 'id' => snapshot.remote_id, 'entities_id' => snapshot.entity_id,
                             'observed_at' => snapshot.observed_at.iso8601)
    end
    { items: items, meta: { page: page, per_page: size, total: data.coverage[:state] == 'unavailable' ? nil : scope.count },
      coverage: data.coverage, observed_at: data.observed_at, period: period,
      scope: 'Candidates require public text in the period before analysis; date_mod alone is not an interaction.' }
  end

  def candidate_selection(filters:)
    raise ArgumentError if @whole_ticket

    data = JrcServiceDesk::Glpi::Overview.new.selection(access: @access, filters: filters)
    data.scope = data.scope.where("payload->>'date' < ?", @to.strftime('%Y-%m-%d %H:%M:%S'))
                     .where("payload->>'date_mod' >= ?", @from.strftime('%Y-%m-%d %H:%M:%S'))
    data
  end

  def analyze(client:, ticket_id:, expected_entity: nil, display_names: true, &block)
    ticket, selected, assignment = collect(client, ticket_id, expected_entity)
    rows = selected.last(LIMIT)
    messages = rows.map { |row| row.slice(:id, :role, :content) }
    fresh = authorize_source!(client, ticket)
    result = { ticket_id: ticket.fetch('id'), period: period, source_version: ticket.fetch('date_mod'),
               ticket_metadata: ticket_metadata(ticket, fresh, assignment), conversation: rows, assignment: assignment,
               source_window: source_window(selected, rows, messages) }
    result.merge!(rows.empty? ? { status: 'no_public_text' } : analyze_selected(ticket, rows, messages, fresh, &block))
    if display_names
      fresh = authorize_source!(client, ticket)
      names = self.class.operator_names(fresh, rows.pluck(:author_id) + assignment.fetch(:technician_ids))
      result[:conversation] = self.class.with_author_names(rows, names)
      result[:author_records] = self.class.with_author_names(result[:author_records], names) if result[:author_records]
      result[:ticket_metadata]['technician'] ||= self.class.assigned_label(assignment.fetch(:technician_ids), names)
    end
    result
  end

  # Re-read the batch's original interval and check its persisted evidence before disclosing any text.
  def detail(client:, ticket_id:, expected_entity:, stored:)
    # Older batches hashed unmasked model inputs. Their text exists only during this read and is never returned.
    legacy_inputs = {} if stored['status'] == 'analyzed' && !stored.key?('author_records') && !stored.dig('source_window', 'conversation_digest')
    ticket, selected, assignment = collect(client, ticket_id, expected_entity, legacy_inputs: legacy_inputs)
    rows = selected.last(LIMIT)
    messages = rows.map do |row|
      input = row.slice(:id, :role, :content)
      input[:content] = legacy_inputs.fetch(row.fetch(:id)) if legacy_inputs
      input
    end
    verify_stored!(stored, ticket.fetch('date_mod'), source_window(selected, rows, messages).stringify_keys, rows)
    fresh = authorize_source!(client, ticket)
    metadata = ticket_metadata(ticket, fresh, assignment)
    names = self.class.operator_names(fresh, rows.pluck(:author_id) + assignment.fetch(:technician_ids))
    metadata['technician'] ||= self.class.assigned_label(assignment.fetch(:technician_ids), names)
    result = stored.merge('title' => metadata.fetch('title'), 'ticket_metadata' => metadata, 'conversation' => self.class.with_author_names(rows, names))
    result['author_records'] = self.class.with_author_names(stored['author_records'], names) if stored['author_records']
    result
  end

  private

  def verify_stored!(stored, version, window, rows)
    changed = stored['period'] != period.stringify_keys || (stored.key?('source_version') && stored['source_version'] != version)
    original = stored['source_window']
    if stored['status'] == 'analyzed'
      changed ||= rows.empty? || !stored.key?('source_version') || !original.is_a?(Hash) || !original.key?('digest')
    else
      changed ||= stored['status'] != 'no_public_text' || rows.any?
    end
    changed ||= original && window.slice(*original.keys) != original
    if stored['author_records']
      facts = %w[id role author_id occurred_at]
      changed ||= stored['author_records'].map { |row| row.slice(*facts) } != rows.map { |row| row.stringify_keys.slice(*facts) }
    end
    raise JrcServiceDesk::Glpi::Error.new('source_changed', 409) if changed
  end

  def collect(client, ticket_id, expected_entity, legacy_inputs: nil)
    query = JrcServiceDesk::Glpi::ResourceQuery.new
    ticket = query.raw(access: @access, client: client, kind: 'tickets', id: ticket_id)
    raise Pundit::NotAuthorizedError if [1, '1', true].include?(ticket['is_deleted'])
    raise Pundit::NotAuthorizedError if expected_entity && ticket.fetch('entities_id').to_s != expected_entity.to_s

    @from = timestamp(ticket.fetch('date')) if @whole_ticket
    actors = query.related(access: @access, client: client, kind: 'actors', ticket_id: ticket.fetch('id')).fetch(:items)
    @technical_user = client.get('getFullSession/').fetch('session').fetch('glpiID').to_s
    records = [{ 'id' => ticket.fetch('id'), 'content' => ticket['content'], 'date' => ticket.fetch('date'),
                 'users_id' => ticket['users_id_recipient'], 'source_type' => 'Ticket' }]
    { 'followups' => 'ITILFollowup', 'solutions' => 'ITILSolution' }.each do |kind, type|
      rows = query.related(access: @access, client: client, kind: kind, ticket_id: ticket.fetch('id')).fetch(:items)
      records.concat(rows.map { |row| row.merge('source_type' => type) })
    end
    selected = records.select { |row| public_record?(row) }.filter_map do |row|
      date = timestamp(row.fetch('date_creation', row['date']))
      next unless date >= @from && date < @to

      text = JrcServiceDesk::Glpi::Normalize.text(row['content']).strip
      next if text.empty?

      id = "#{row.fetch('source_type')}/#{JrcServiceDesk::Input.id(row.fetch('id'))}"
      if legacy_inputs
        legacy_inputs[id] = text.first(CHARACTERS)
        truncated = text.length > CHARACTERS
        content = legacy_display_text(text)
      else
        masked = JrcServiceDesk::Glpi::SentimentEvidence.mask(text)
        truncated = masked.length > CHARACTERS
        content = masked.first(CHARACTERS)
      end
      { id: id,
        role: role(row['users_id'], actors), author_id: row['users_id'].to_i.positive? ? row['users_id'].to_i : nil,
        content: content, occurred_at: date.iso8601, truncated: truncated }
    end.sort_by { |row| [row[:occurred_at], row[:id]] }
    assignment = {
      technician_ids: actors.select { |actor| actor['type'].to_i == 2 }.map { |actor| actor['users_id'].to_i }.select(&:positive?).uniq,
      group_ids: assigned_groups(query, client, ticket)
    }
    [ticket, selected, assignment]
  end

  def legacy_display_text(text)
    evidence = JrcServiceDesk::Glpi::SentimentEvidence
    cut = CHARACTERS
    if text.length > cut
      # A historical character cutoff may bisect an identifier. Include the rest of that identifier only for masking.
      [evidence::EMAIL, evidence::DOCUMENT, evidence::PHONE].each do |pattern|
        text.scan(pattern) do
          match = Regexp.last_match
          cut = [cut, match.end(0)].max if match.begin(0) < CHARACTERS && match.end(0) > CHARACTERS
        end
      end
    end
    evidence.mask(text.first(cut))
  end

  def ticket_metadata(ticket, access, assignment)
    metadata = ticket.slice(*TICKET_FIELDS).merge('title' => JrcServiceDesk::Glpi::Normalize.text(ticket['name']))
    labels = JrcServiceDesk::GlpiTicketSnapshot.current_for(access.connection)
             .where(remote_id: ticket.fetch('id'), entity_id: ticket.fetch('entities_id'), unit_id: access.unit_for(ticket.fetch('entities_id').to_i))
             .where("payload->>'date_mod' = ?", ticket.fetch('date_mod')).pick(Arel.sql("payload->'technician'"), Arel.sql("payload->'group'"))
    if labels
      metadata['technician'] = self.class.source_label(labels.first) if assignment.fetch(:technician_ids).present?
      metadata['group'] = self.class.source_label(labels.last) if assignment.fetch(:group_ids).present?
    end
    metadata
  end

  def candidate_ids(client)
    options = client.get('listSearchOptions/Ticket/')
    raise JrcServiceDesk::Glpi::Error.new('invalid_response') unless options.is_a?(Hash)
    fields = { 'id' => ['glpi_tickets', 'id'], 'opened' => ['glpi_tickets', 'date'],
               'modified' => ['glpi_tickets', 'date_mod'], 'entity' => ['glpi_entities', 'completename'] }.transform_values do |table, field|
      found = options.find { |key, row| key.to_s.match?(/\A[1-9]\d*\z/) && row.is_a?(Hash) && row['table'] == table && row['field'] == field }
      raise JrcServiceDesk::Glpi::Error.new('search_schema_unsupported', 422) unless found

      JrcServiceDesk::Input.id(found.first)
    end
    # Collection validates GLPI 10's native ID column; never guess another ID.
    raise JrcServiceDesk::Glpi::Error.new('search_schema_unsupported', 422) unless fields.fetch('id') == 2

    criteria = [{ 'criteria' => @access.entity_ids.map { |id| condition(fields.fetch('entity'), 'equals', id, 'OR') } },
                condition(fields.fetch('opened'), 'lessthan', @to.strftime('%Y-%m-%d %H:%M:%S')),
                condition(fields.fetch('modified'), 'morethan', (@from - 1.second).strftime('%Y-%m-%d %H:%M:%S'))]
    parameters = { 'criteria' => criteria, 'forcedisplay' => [fields.fetch('id')], 'is_deleted' => 0,
                   'sort' => fields.fetch('id'), 'order' => 'DESC', 'range' => '0-0' }
    first = client.get('search/Ticket/', parameters)
    rows = first.fetch('data') do
      raise JrcServiceDesk::Glpi::Error.new('invalid_response') unless [0, '0'].include?(first.fetch('totalcount'))

      []
    end
    rows = rows.values if rows.is_a?(Hash)
    unless rows.is_a?(Array) && rows.size <= 1 && first.fetch('totalcount').to_s.match?(/\A\d+\z/)
      raise JrcServiceDesk::Glpi::Error.new('invalid_response')
    end
    if rows.empty? && first.fetch('totalcount').to_i.positive?
      raise JrcServiceDesk::Glpi::Error.new('source_changed', 409)
    end
    return [] if rows.empty?

    high_water = JrcServiceDesk::Input.id(rows.first.fetch(fields.fetch('id').to_s))
    # GLPI 10 numeric fields encode comparisons in the value. A numeric
    # `lessthan` search type alone is treated as equality by that version.
    criteria << condition(fields.fetch('id'), 'contains', "<=#{high_water}")
    # Enumerate IDs quickly before individual authorization/detail reads. New
    # tickets cannot shift this window; Collection still rejects source drift.
    ids = client.collection('search/Ticket/', parameters.except('range').merge('order' => 'ASC'), batch_size: 1000)
                .map { |row| JrcServiceDesk::Input.id(row.fetch(fields.fetch('id').to_s)) }
    raise JrcServiceDesk::Glpi::Error.new('source_changed', 409) unless ids.include?(high_water)

    ids
  end

  def condition(field, searchtype, value, link = 'AND')
    { 'field' => field, 'searchtype' => searchtype, 'value' => value, 'link' => link }
  end

  def assigned_groups(query, client, ticket)
    rows = query.related(access: @access, client: client, kind: 'actor_groups', ticket_id: ticket.fetch('id')).fetch(:items)
    rows.select { |group| group['type'].to_i == 2 }.map { |group| group['groups_id'].to_i }.select(&:positive?).uniq
  rescue Pundit::NotAuthorizedError
    nil
  rescue JrcServiceDesk::Glpi::Error => e
    raise unless e.http_status == 403

    nil
  end

  def source_window(selected, rows, messages)
    { references: messages.pluck(:id), digest: Digest::SHA256.hexdigest(messages.to_json),
      conversation_digest: Digest::SHA256.hexdigest(rows.to_json),
      text_records_in_period: selected.size, analyzed_records: rows.size, omitted_records: selected.size - rows.size,
      truncated_records: rows.count { |row| row[:truncated] }, characters_per_record: CHARACTERS,
      first_at: rows.first&.fetch(:occurred_at), last_at: rows.last&.fetch(:occurred_at) }
  end

  def authorize_source!(client, ticket)
    fresh = JrcServiceDesk::Glpi::Access.new(@access.context.to_h).ready!
    raise Pundit::NotAuthorizedError unless fresh.context.capability?(:dashboard_view)
    unless fresh.connection.id == @access.connection.id && fresh.connection.lock_version == @access.connection.lock_version
      raise JrcServiceDesk::Glpi::Error.new('configuration_changed', 409)
    end
    fresh.authorize_ticket!(client, ticket)
    fresh
  end

  def analyze_selected(ticket, rows, messages, fresh)
    payload = { account_id: @access.context.account.id, request_id: SecureRandom.uuid,
                source: { system: 'glpi', resource_type: 'Ticket', resource_id: ticket.fetch('id').to_s }, messages: messages }
    if ENV['BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID'] == payload[:account_id].to_s
      payload[:rubric] = JrcServiceDesk::Glpi::ResponseQuality::VERSION
    end
    yield if block_given?
    result = JrcNico::OperationalInference.metered(account: fresh.context.account, user: fresh.context.user, kind: 'sentiment',
                                                 reservation_tokens: payload.to_json.bytesize + 16_000,
                                                 request_id: payload[:request_id]) do |provider, ledger|
      JrcNico::RuntimeClient.new(provider: provider, ledger: ledger).sentiment(payload)
    end
    report = result.fetch('report')
    references = messages.pluck(:id)
    evidence = report['evidence']
    unless evidence.is_a?(Array) && evidence.all? { |item| item.is_a?(Hash) && references.include?(item['message_id']) }
      raise JrcNico::RuntimeClient::Error, 'invalid_response'
    end
    rubric = JrcServiceDesk::Glpi::ResponseQuality.evaluate(report['response_quality'], messages) if payload[:rubric]

    { status: 'analyzed', inferred: true, analyzed_at: Time.current.iso8601, model: result.fetch('model'),
      report: report.except('response_quality'),
      usage: result.fetch('usage'),
      author_records: JrcServiceDesk::Glpi::SentimentEvidence.author_records(rows),
      limitations: 'Inferred sentiment, not a customer satisfaction survey. Public text only; no attachments, audio or private notes.' }.tap do |analysis|
      analysis[:quality_rubric] = rubric if rubric
    end
  end

  def timestamp(value)
    raise ArgumentError unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}\z/)

    @zone.strptime(value.tr('T', ' '), '%Y-%m-%d %H:%M:%S')
  end

  def role(user_id, actors)
    return 'unknown' if user_id.to_s == @technical_user

    types = actors.select { |actor| user_id.to_i.positive? && actor['users_id'].to_s == user_id.to_s }.map { |actor| actor['type'].to_i }.uniq
    return 'customer' if types == [1]
    return 'operator' if types == [2]

    'unknown'
  end

  def public_record?(row)
    return [0, '0', false].include?(row['is_private']) if row['source_type'] == 'ITILFollowup'

    ![1, '1', true].include?(row['is_private'])
  end

  def period
    return { scope: 'ticket', from: @from.iso8601, to_exclusive: @to.iso8601, requested_to_exclusive: @to.iso8601,
             timezone: @zone.tzinfo.name, partial: false } if @whole_ticket

    { from: @from.iso8601, to_exclusive: @to.iso8601, requested_to_exclusive: @requested_to.iso8601,
      timezone: @zone.tzinfo.name, partial: @to < @requested_to }
  end
end
