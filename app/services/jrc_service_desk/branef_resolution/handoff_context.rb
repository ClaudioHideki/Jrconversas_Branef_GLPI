# frozen_string_literal: true

# Contact data belongs to the current protocol. Never copy the full identifier into the ticket.
class JrcServiceDesk::BranefResolution::HandoffContext
  LABELS = {
    %w[sisvisa agente_da_visa] => ['admin-sisvisa', '#EB144C'],
    %w[sisvisa regulado] => ['regulado-sisvisa', '#F78DA7'],
    %w[sivisa_plus agente_da_visa] => ['admin-sivisa-plus', '#FCB900'],
    %w[sivisa_plus regulado maringa] => ['regulado-maringa', '#FCB900'],
    %w[sivisa_plus regulado itabuna] => ['regulado-sisvisa-plus-itabuna', '#FFFF00'],
    %w[sivisa_plus regulado alagoinhas] => ['regulado-sivisa-plus-alagoinhas', '#FFF000'],
    ['pgcp', nil] => ['pgcp', '#0693E3']
  }.freeze

  def self.capture(conversation, arguments, &on_profile)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation) && !arguments['capture_error']

    configuration = JrcServiceDesk::IntakeConfiguration.lock('FOR SHARE').find_by(
      id: arguments.fetch('configuration_id'), revision: arguments.fetch('configuration_revision'), account_id: conversation.account_id,
      inbox_id: conversation.inbox_id, current: true, enabled: true, remote_writes_enabled: true
    )
    return unless configuration

    new(conversation, configuration, arguments.fetch('input')).capture(&on_profile)
  end

  def initialize(conversation, configuration, input)
    @conversation = conversation
    @configuration = configuration
    @input = input
  end

  def capture
    return capture_triage if @input.except('email', 'identifier').values.all?(&:blank?)

    profile = @input.values_at('system', 'profile', 'location')
    routes = @configuration.mappings.fetch('routes', [])
    return unless routes.any? { |route| route.values_at('system', 'profile', 'location') == profile }

    attendance = @conversation.branef_attendances.open.first
    yield profile if attendance && block_given?
    labels = apply_label(profile, attendance)
    if attendance
      selectors = selected_route || navigation_hint(attendance, profile)
      context = attendance.resolution.merge(contact_fields)
      context['automatic_labels'] = labels if labels
      attendance.update!(resolution: context.merge('ura_route' => {
        'configuration_id' => @configuration.id, 'selectors' => selectors
      }))
    end
    # All three fields are rendered empty only on the partial transfer. Completed intake uses Submission's full validation.
    %w[identifier email description].all? { |field| @input[field] == '' }
  end

  private

  def navigation_hint(attendance, profile)
    path = attendance.resolution.dig('ura_wait', 'navigation')
    return unless path && path.values_at('system', 'profile', 'location') == profile

    route = JrcServiceDesk::Intake::UraSelection.match(@configuration, path)
    return path.slice('system', 'location', 'profile') unless route

    facets = JrcServiceDesk::BranefResolution::CategoryChoices.new(@configuration).facets(route)
    path.merge('subject_label' => facets['subject'])
  end

  def contact_fields
    nodes = JrcFlows::BranefUraNodes
    email = nodes.capture('email', @input['email'].to_s)
    value = @input['identifier'].to_s
    cpf = nodes.capture('cpf', value)
    document = cpf || nodes.capture('cnpj', value)
    fields = {}
    fields['requester_email'] = email if email && email.size <= 254
    fields['requester_document'] = "#{cpf ? 'CPF' : 'CNPJ'} •••• #{document.last(4)}" if document
    fields
  end

  def capture_triage
    attendance = @conversation.branef_attendances.open.first
    return unless attendance

    fields = contact_fields
    attendance.update!(resolution: attendance.resolution.merge(fields)) if fields.any?
    true
  end

  def selected_route
    catalogue = JrcServiceDesk::Intake::Catalogue.new(@configuration.catalogue)
    JrcServiceDesk::Intake::Input.new(catalogue, classification: @configuration.mappings['classification'])
                                 .selection(@input).slice(*JrcServiceDesk::Intake::Mapping::SELECTORS, 'subject_label')
  rescue ArgumentError, KeyError
    nil
  end

  def apply_label(profile, attendance)
    title, color = LABELS[profile] || LABELS[profile.first(2)]
    return unless title

    definition = @conversation.account.labels.lock('FOR SHARE').find_by(title: title)
    return unless definition && definition.color.casecmp?(color)

    tracked = attendance&.resolution&.fetch('automatic_labels', nil)
    retained = @conversation.label_list.to_a
    if attendance && tracked.nil?
      previous = @conversation.branef_attendances.where('id < ?', attendance.id).order(id: :desc).first
      retained -= Array(previous&.resolution&.fetch('automatic_labels', nil)) & LABELS.values.map(&:first)
    end
    assigned = Array(tracked)
    assigned |= [title] unless retained.include?(title)
    updated = retained | [title]
    @conversation.update!(label_list: updated) unless @conversation.label_list.sort == updated.sort
    assigned
  end
end
