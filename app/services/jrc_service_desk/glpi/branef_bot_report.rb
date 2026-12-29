# frozen_string_literal: true

# The dashboard has already checked the administrator and primary GLPI binding.
# Start from JRC protocols so an open wait without a GLPI ticket is still visible.
class JrcServiceDesk::Glpi::BranefBotReport
  Attendance = JrcServiceDesk::BranefAttendance
  Inactivity = JrcServiceDesk::Intake::UraInactivity

  def initialize(account)
    @account = account
    @now = Time.current
  end

  def call
    raise Pundit::NotAuthorizedError unless Attendance.enabled_for_account?(@account.id)

    items = []
    protocols.find_in_batches(batch_size: 300) do |batch|
      stages = prompt_stages(batch)
      batch.each { |record| items << project(record, stages) }
    end
    { items: items, observed_at: @now.iso8601 }
  end

  private

  def protocols
    conversations = @account.conversations.where(inbox_id: Attendance.inbox_ids)
    Attendance.where(conversation_id: conversations.select(:id))
              .where("jsonb_exists_any(resolution, ARRAY['ura_wait','native_menu_wait','ura_completion_cause'])")
              .select(:id, :conversation_id, :first_message_id, :created_at, :closed_at, :state, :resolution, :remote_id)
              .preload(conversation: :contact)
  end

  def wait(record)
    record.resolution['ura_wait'] || record.resolution['native_menu_wait'] || {}
  end

  # Return a fixed category, never free text, the request body or the transcript.
  def prompt_stages(batch)
    ids = batch.filter_map { |record| wait(record)['menu_id'] }
    Message.outgoing.where(account_id: @account.id, conversation_id: batch.map(&:conversation_id), id: ids, private: false)
           .pluck(:conversation_id, :id, :content).to_h { |conversation, id, text| [[conversation, id], stage(text.to_s)] }
  end

  def stage(text)
    case text
    when /qual documento|informe o (?:cpf|cnpj)/i then 'document'
    when /(?:seu|um) e-mail/i then 'email'
    when /como prefere continuar/i then 'handoff'
    when /selecione .*sistema/i then 'menu'
    when /qual secretaria|localidade/i then 'location'
    when /dúvida|encerrar atendimento/i then 'guide'
    else 'other'
    end
  end

  def project(record, stages)
    conversation = record.conversation
    contact = conversation.contact
    prompt = wait(record)
    deadline = Time.zone.iso8601(prompt['deadline']) if prompt['deadline'].present?
    status = outcome(record, prompt, deadline)
    {
      protocol: record.protocol, conversation: conversation.display_id,
      contact_id: conversation.contact_id, customer: contact&.account_id == @account.id ? contact.name : nil,
      ticket: record.remote_id, started_at: record.created_at, closed_at: record.closed_at,
      bot_assignment_verified: %w[resolved inactive].include?(status) && record.resolution['ura_verified_bot_group_id'].present?,
      outcome: status, stage: stages.fetch([record.conversation_id, prompt['menu_id']], 'unknown'),
      deadline: %w[waiting overdue inactive].include?(status) ? deadline : nil
    }
  end

  def outcome(record, prompt, deadline)
    return 'human' if record.resolution['human_handoff'].present?

    if record.closed_at && record.state == 'confirmed' && record.remote_id
      case record.resolution['ura_completion_cause']
      when Inactivity::FAQ_CAUSE then return 'resolved'
      when Inactivity::CAUSE then return 'inactive'
      end
    end
    return 'inactive' if record.closed_at && prompt['state'] == 'expired_outside_hours'
    return 'other' if record.closed_at
    return 'human' if record.conversation.team_id || record.conversation.assignee_id
    return 'outside_hours' if prompt['state'] == 'outside_hours'
    return 'attention' unless %w[entry armed cancelled admitted].include?(prompt['state'])
    return 'active' unless prompt['state'] == 'armed' && deadline

    deadline <= @now ? 'overdue' : 'waiting'
  end
end
