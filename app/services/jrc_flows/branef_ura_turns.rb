# frozen_string_literal: true

# Applied inside the existing ownership lease, conversation lock and run transaction.
module JrcFlows::BranefUraTurns
  private

  def authorized?
    super && (!JrcFlows::BranefUraLifecycle.profile?(@run.settings) || JrcFlows::BranefUraLifecycle.current?(@run))
  end

  def perform_locked(message, wake_version)
    return super unless JrcFlows::BranefUraLifecycle.profile?(@run.settings)
    return super unless authorized? && !human_owned?

    if message
      return unless JrcFlows::BranefUraLifecycle.incoming?(@conversation, @run.settings, message)

      super(nil, nil) if @run.status == 'running'
      process_customer_turns(message) { |input| super(input, nil) }
    elsif wake_version && @run.status == 'waiting' && @run.wake_version == wake_version && @run.wake_at && @run.wake_at <= Time.current
      before_deadline = pending_inputs.where(created_at: ..@run.wake_at).last
      process_customer_turns(before_deadline) { |input| super(input, nil) } if before_deadline
      return if @run.wake_version != wake_version

      return super unless JrcFlows::BranefUraLifecycle.first_menu_due?(@run, wake_version, Time.current)

      JrcFlows::BranefUraLifecycle.expire_first_menu(@run)
    else
      super
      # A later input's dispatch can already have finished before the first dispatch creates the run.
      latest = pending_inputs.last if !wake_version && @run.status == 'waiting'
      process_customer_turns(latest) { |input| super(input, nil) } if latest
    end
  end

  def process_customer_turns(event_message)
    return if event_message.id <= @run.last_message_id

    inputs = pending_inputs.where(id: ..event_message.id)
    inputs.order(:id).each do |input|
      break unless @run.status == 'waiting' && authorized? && !human_owned?
      break unless JrcFlows::BranefUraLifecycle.incoming?(@conversation, @run.settings, input)

      JrcFlows::BranefMenuDeadline.new(@run).cancel_on_reply
      yield input
    end
  end

  def pending_inputs
    JrcServiceDesk::Intake::NativeEntryProtocol.inputs_after(@conversation, @run.last_message_id)
  end
end
