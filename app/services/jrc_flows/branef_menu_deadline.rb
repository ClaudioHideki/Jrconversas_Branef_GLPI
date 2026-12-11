# frozen_string_literal: true

class JrcFlows::BranefMenuDeadline
  KEY = 'native_menu_wait'

  def initialize(run)
    @run = run
    @conversation = run.conversation
    @attendance = @conversation.branef_attendances.open.first
    @wait = @attendance&.resolution&.fetch(KEY, nil)
  end

  def arm(menu)
    return unless @attendance && @attendance.protocol == @run.variables['branef_protocol'] && !@wait
    return unless @run.last_message_id == @attendance.first_message_id && menu.conversation_id == @conversation.id && menu.outgoing? && !menu.private?
    return unless menu.content_attributes.values_at('jrc_flow_run_id', 'jrc_flow_node_id') == [@run.id, @run.node_id]

    config = configuration
    return unless config

    @wait = { 'run_id' => @run.id, 'episode_key' => SecureRandom.uuid, 'configuration_id' => config.id,
              'menu_id' => menu.id, 'first_message_id' => @attendance.first_message_id,
              'revision' => Conversation.where(id: @conversation.id).pick(:jrc_effect_control_revision), 'deadline' => (menu.created_at + 10.minutes).iso8601(6) }
    @wait['origin'] = JrcServiceDesk::Intake::NativeMenuOrigin.capture(@run) if JrcServiceDesk::Intake::UraInactivity.classification_ready?(config)
    write('armed')
  end

  def cancel_on_reply
    write('cancelled') if armed?
  end

  def confirm_delivery(menu)
    return unless @wait && @wait.values_at('run_id', 'menu_id') == [@run.id, menu.id] && @wait['confirmed_at'].nil?
    return unless %w[armed menu_delivery_unconfirmed].include?(@wait['state']) && unchanged?

    accepted = Time.current
    deadline = accepted + 10.minutes
    @wait.merge!('confirmed_at' => accepted.iso8601(6), 'deadline' => deadline.iso8601(6))
    write('armed')
    @run.update!(wake_at: deadline, wake_version: @run.wake_version + 1)
    JrcFlows::ResumeJob.set(wait_until: deadline).perform_later(@run.id, @run.wake_version)
  end

  def expire
    return unless armed? && Time.current >= Time.iso8601(@wait.fetch('deadline'))
    return write('cancelled') unless unchanged?
    return write('menu_delivery_unconfirmed') unless @wait['confirmed_at'] && delivered?

    config = configuration
    return write('configuration_changed') unless config && config.id == @wait['configuration_id']
    return write('category_pending') unless JrcServiceDesk::Intake::UraInactivity.classification_ready?(config)

    admit(config)
  end

  private

  def admit(config)
    origin = @wait['origin']
    return write('configuration_changed') unless origin && origin == JrcServiceDesk::Intake::NativeMenuOrigin.capture(@run)

    member = @conversation.account.account_users.find_by(user_id: origin.fetch('actor_id'), role: 'administrator')
    return write('authorization_changed') unless member

    JrcServiceDesk::BranefResolution::Transcript.capture_bot!(@conversation)
    source = origin.merge('ura_inactivity' => true, 'attendance_id' => @attendance.id, 'branef_protocol' => @attendance.protocol,
                          'last_incoming_id' => @attendance.first_message_id, 'control_revision' => @wait.fetch('revision'))
    demand = JrcServiceDesk::IntakeDemand.create!(
      account: @conversation.account, conversation: @conversation, inbox: @conversation.inbox, contact: @conversation.contact, account_user: member,
      intake_configuration: config, episode_key: @wait.fetch('episode_key'), state: 'queued', normalized_input: {},
      source_context: source, fingerprint: JrcServiceDesk::CanonicalJson.digest(@wait)
    )
    @wait['demand_id'] = demand.id
    write('admitted')
  end

  def armed?
    @wait && @wait['state'] == 'armed' && @wait['run_id'] == @run.id
  end

  def configuration
    return unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(@conversation)

    config_id = JrcServiceDesk::Intake::UraInactivityScope.configuration_id(@conversation)
    JrcServiceDesk::IntakeConfiguration.find_by(id: config_id, account_id: @run.account_id, inbox_id: @conversation.inbox_id)
  end

  def unchanged?
    JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(@conversation.reload) &&
      @conversation.jrc_effect_control_revision == @wait.fetch('revision') &&
      !JrcServiceDesk::Intake::NativeEntryProtocol.inputs_after(@conversation, @wait.fetch('first_message_id')).exists?
  end

  def delivered?
    menu = @conversation.messages.find_by(id: @wait.fetch('menu_id'))
    JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, @run.id, @run.node_id)
  end

  def write(state)
    @wait['state'] = state
    @attendance.update!(resolution: @attendance.resolution.merge(KEY => @wait))
  end
end
