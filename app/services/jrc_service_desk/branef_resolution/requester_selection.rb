# frozen_string_literal: true

module JrcServiceDesk::BranefResolution::RequesterSelection
  def submit_form(params)
    attributes = params.permit(:configuration_id, :route_index, :subject, :solution, :intent, :protocol, :requester_email)
    submit(attributes.reverse_merge(intent: 'resolve'))
  end

  private

  def escalation_enabled?
    ENV['BRANEF_GLPI_N3_GROUP_ID'].to_s.match?(/\A[1-9]\d*\z/)
  end

  def verify_protocol!(attendance, params)
    return unless escalation_enabled? || params[:protocol].present?

    raise JrcServiceDesk::BranefResolution::Invalid, 'conversation_changed' unless attendance.protocol == params[:protocol]
  end

  def requester_preview(attendance)
    { protocol: attendance&.protocol, requires_requester: escalation_enabled?, requester_locked: attendance&.remote_id.present?,
        requester_email: attendance&.resolution&.fetch('requester_email', nil) || @conversation.contact.email }
  end

  def requester_selection!(selection, attendance, params)
    email = params[:requester_email].to_s.strip.presence
    email = attendance.resolution['requester_email'] if attendance.remote_id
    raise JrcServiceDesk::BranefResolution::Invalid, 'requester_required' if !email && params[:intent] == 'plan'
    raise JrcServiceDesk::BranefResolution::Invalid, 'invalid_requester' if email && (email.size > 254 || !URI::MailTo::EMAIL_REGEXP.match?(email))

    selection['requester_email'] = email
    selection['n3_group_id'] = Integer(ENV.fetch('BRANEF_GLPI_N3_GROUP_ID')) if params[:intent] == 'plan'
  end
end
