# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::N3Return
  def initialize(attendance)
    @attendance = attendance
    @conversation = attendance.conversation
    member = attendance.account_user
    raise Pundit::NotAuthorizedError unless member&.account_id == @conversation.account_id

    @identity = { account: @conversation.account, user: member.user, account_user: member }
  end

  def call
    authorize!
    result = read_solution
    return unless result

    @conversation.with_lock do
      @attendance.lock!
      return if @attendance.resolution['n3_return']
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
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    preserve_reentry = reentry.available?(@conversation, @attendance)
    body = "Retorno automático do GLPI · N3 · #{@attendance.protocol} · GLPI ##{@attendance.remote_id}\n#{result.fetch('content')}"
    @conversation.messages.create!(
      account: @conversation.account, inbox: @conversation.inbox, sender: @identity.fetch(:user),
      message_type: :outgoing, private: true, content: body,
      additional_attributes: { JrcServiceDesk::BranefResolution::N3WhatsappNotice::INTERNAL_MARKER => true }
    )
    receipt = JrcServiceDesk::BranefResolution::N3WhatsappNotice.new(@attendance, @conversation, @identity.fetch(:user)).enqueue(result)
    @attendance.resolution = @attendance.resolution.merge('n3_return' => result.except('content'))
    @attendance.resolution = @attendance.resolution.merge('n3_whatsapp' => receipt) if receipt
    reentry.capture(@conversation, @attendance) if preserve_reentry
    @attendance.save!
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
        'content' => solution.fetch('content'), 'received_at' => Time.current.iso8601 }
    end
  end
end
