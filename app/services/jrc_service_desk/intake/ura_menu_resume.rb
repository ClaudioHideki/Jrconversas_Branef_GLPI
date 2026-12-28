# frozen_string_literal: true

module JrcServiceDesk::Intake::UraMenuResume
  def self.apply_status(conversation, user, token, params)
    return restart(conversation, user, token) if params[:status] == 'pending' && params[:jrc_restart_ura] == true && !params[:snoozed_until]

    conversation.status = params[:status]
    conversation.snoozed_until = yield if params[:snoozed_until]
    conversation.save!
  end

  # Only the Broker's New Session command includes the restart flag. Keep the
  # open protocol and bind the next menu to the most recent live customer input.
  def self.restart(conversation, user, token)
    conversation.with_lock('FOR NO KEY UPDATE') do
      conversation.pending!
      clock = JrcServiceDesk::Intake::UraMenuClock
      config_id = clock.configuration_id(conversation)
      clock.new(conversation.reload, config_id).resume(user, token) if config_id && user.is_a?(User) && token&.owner == user
      true
    end
  end
  private_class_method :restart

  def resume(user, token)
    return unless unattended?

    @attendance = @conversation.branef_attendances.open.find_by(state: 'open')
    return unless @attendance && resumable_wait?(user, token)

    incoming = latest_live_input
    return unless incoming

    capture_entry(user, token, incoming.id)
  rescue Pundit::NotAuthorizedError, ActiveRecord::RecordNotFound
    nil
  end

  private

  def latest_live_input
    incoming = @conversation.messages.incoming.reorder(id: :desc).first
    incoming if incoming && live_mirror?(incoming) && incoming.sender == @conversation.contact
  end

  def resumable_wait?(user, token)
    @wait = @attendance.resolution['ura_wait']
    return true unless @wait

    %w[entry armed cancelled outside_hours].include?(@wait['state']) && original_actor?(user, token)
  end
end
