# frozen_string_literal: true

module JrcServiceDesk::BranefResolution::RequesterSelection
  def submit_form(params)
    attributes = params.permit(:configuration_id, :route_index, :subject, :solution, :intent, :protocol, :requester_email, :escalation_group_id)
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

  def escalation_groups
    return [] unless escalation_enabled?

    [{ id: Integer(ENV.fetch('BRANEF_GLPI_N3_GROUP_ID')), name: 'Suporte N3' }]
  end

  def requester_preview(attendance)
    { escalation_groups: escalation_groups,
      protocol: attendance&.protocol, requires_requester: escalation_enabled?, requester_locked: attendance&.remote_id.present?,
      requester_email: attendance&.resolution&.fetch('requester_email', nil) || @conversation.contact.email }
  end

  def requester_selection!(selection, attendance, params)
    email = params[:requester_email].to_s.strip.presence
    email = attendance.resolution['requester_email'] if attendance.remote_id
    raise JrcServiceDesk::BranefResolution::Invalid, 'requester_required' if !email && !attendance.remote_id
    raise JrcServiceDesk::BranefResolution::Invalid, 'invalid_requester' if email && (email.size > 254 || !URI::MailTo::EMAIL_REGEXP.match?(email))

    selection['requester_email'] = email
    return unless params[:intent] == 'plan'

    group = escalation_groups.first.fetch(:id)
    if params.key?(:escalation_group_id) && params[:escalation_group_id].to_s != group.to_s
      raise JrcServiceDesk::BranefResolution::Invalid, 'invalid_escalation_group'
    end

    selection['n3_group_id'] = group
    selection['opening_status'] = 1 unless selection['reference_id'] || selection['demand_id'] || attendance.remote_id
  end
end
