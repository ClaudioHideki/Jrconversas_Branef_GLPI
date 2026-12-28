# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::N3Return
  Notice = JrcServiceDesk::BranefResolution::N3WhatsappNotice

  def initialize(attendance)
    @attendance = attendance
    @conversation = attendance.conversation
    member = attendance.account_user
    raise Pundit::NotAuthorizedError unless member&.account_id == @conversation.account_id

    @identity = { account: @conversation.account, user: member.user, account_user: member }
  end

  def call
    authorize!
    result = JrcServiceDesk::BranefResolution::EscalationReceipt.set(attendance: @attendance) { read_solution }
    return unless result

    @conversation.with_lock do
      @attendance.lock!
      return if @attendance.resolution['n3_return'] && !@attendance.resolution[Notice::PENDING]
      return if @attendance.closed_at && !@attendance.resolution['ticket_continues']
      return unless @attendance.state == 'confirmed' && @attendance.resolution['intent'] == 'plan'
      return unless @attendance.remote_id.to_s == result.fetch('ticket_id')

      authorize!
      record_solution(result)
      @conversation.update!(status: :open, snoozed_until: nil) if !@attendance.closed_at && @conversation.snoozed?
    end
  end

  private

  def record_solution(result)
    notice = Notice.new(@attendance, @conversation, @identity.fetch(:user))
    resolution = @attendance.resolution.except(Notice::PENDING, 'n3_source_retry_at')
    resolution['n3_return'] = result.except('content')
    if notice.pending?(result)
      @attendance.update!(resolution: resolution.merge(Notice::PENDING => true))
      return
    end

    preserve_closed_reentry do
      record_note(result) if !@attendance.resolution['n3_return'] || @attendance.resolution[Notice::PENDING]
      receipt = notice.enqueue(result)
      resolution['n3_whatsapp'] = receipt if receipt
      @attendance.resolution = resolution
    end
    @attendance.save!
  end

  def preserve_closed_reentry
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    latest = @conversation.branef_attendances.order(id: :desc).first
    latest = @attendance if latest&.id == @attendance.id
    preserve = reentry.available?(@conversation, latest)
    yield
    return unless preserve

    reentry.capture(@conversation, latest)
    latest.save! unless latest == @attendance
  end

  def record_note(result)
    body = "Retorno automático do GLPI · N3 · #{@attendance.protocol} · GLPI ##{@attendance.remote_id}\n#{result.fetch('content')}"
    @conversation.messages.create!(
      account: @conversation.account, inbox: @conversation.inbox, sender: @identity.fetch(:user),
      message_type: :outgoing, private: true, content: body,
      additional_attributes: { Notice::INTERNAL_MARKER => true }
    )
  end

  def authorize!
    raise Pundit::NotAuthorizedError unless JrcServiceDesk::BranefAttendance.enabled?(@conversation) &&
                                           ConversationPolicy.new(@identity, @conversation).show?

    @access = JrcServiceDesk::BranefResolution::Permission.access!(@identity)
    raise Pundit::NotAuthorizedError unless @access.connection.id == @attendance.resolution.fetch('connection_id')
  end

  def read_solution
    id = @attendance.remote_id
    identity = { glpi_connection_id: @access.connection.id, itemtype: 'Ticket', remote_id: id }
    links = JrcServiceDesk::GlpiReferenceLink.where(account_id: @conversation.account_id, conversation_id: @conversation.id)
    link = links.joins(:glpi_reference).find_by!(JrcServiceDesk::GlpiReference.table_name => identity)
    reference = JrcServiceDesk::Glpi::Reference.new(link.glpi_reference.reference)
    JrcServiceDesk::Glpi::Client.new(@access.connection).session do |client|
      ticket = reference.authorize!(access: @access, client: client, operational: true)
      next unless [5, 6].include?(ticket['status'].to_i) && ticket['name'].to_s.start_with?("[#{@attendance.protocol}]")

      rows = JrcServiceDesk::Glpi::ResourceQuery.new.related(access: @access, client: client, kind: 'solutions', ticket_id: id)
      solution = rows.fetch(:items).max_by { |row| row.fetch('id').to_i }
      next if solution && (solution['status'].to_i == 4 || [true, 1, '1'].include?(solution['is_private']))
      next if solution.blank? || solution['content'].blank?

      { 'ticket_id' => id.to_s, 'solution_id' => solution.fetch('id'), 'status' => ticket.fetch('status'),
        'content' => solution.fetch('content'), 'received_at' => Time.current.iso8601, 'solved_at' => solved_at(ticket) }.compact
    end
  rescue JrcServiceDesk::Glpi::Error => e
    raise unless e.code == 'ERROR_ITEM_NOT_FOUND' && e.http_status == 404

    defer_missing_ticket
  end

  def defer_missing_ticket
    @attendance.with_lock do
      return if @attendance.resolution['n3_return'] && !@attendance.resolution[Notice::PENDING]

      retry_at = 6.hours.from_now.utc.iso8601
      @attendance.update!(resolution: @attendance.resolution.merge('n3_source_retry_at' => retry_at))
    end
    nil
  end

  def solved_at(ticket)
    value = ticket['solvedate']
    return unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})?\z/)

    Time.find_zone!(@access.connection.timezone).parse(value).iso8601
  rescue ArgumentError, RangeError
    nil
  end
end
