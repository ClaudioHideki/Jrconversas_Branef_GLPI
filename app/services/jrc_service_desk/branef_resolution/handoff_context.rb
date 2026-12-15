# frozen_string_literal: true

# Records only catalogue selectors for the current Branef attendance. Handoff holds the conversation lock.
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

  def self.capture(conversation, arguments)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation) && !arguments['capture_error']

    configuration = JrcServiceDesk::IntakeConfiguration.lock('FOR SHARE').find_by(
      id: arguments.fetch('configuration_id'), revision: arguments.fetch('configuration_revision'), account_id: conversation.account_id,
      inbox_id: conversation.inbox_id, current: true, enabled: true, remote_writes_enabled: true
    )
    return unless configuration

    new(conversation, configuration, arguments.fetch('input')).capture
  end

  def initialize(conversation, configuration, input)
    @conversation = conversation
    @configuration = configuration
    @input = input
  end

  def capture
    profile = @input.values_at('system', 'profile', 'location')
    routes = @configuration.mappings.fetch('routes', [])
    return unless routes.any? { |route| route.values_at('system', 'profile', 'location') == profile }

    apply_label(profile)
    attendance = @conversation.branef_attendances.open.first
    if attendance
      selectors = selected_route
      context = attendance.resolution.dup
      email = @input['email'].to_s.strip
      context['requester_email'] = email if email.size <= 254 && URI::MailTo::EMAIL_REGEXP.match?(email)
      attendance.update!(resolution: context.merge('ura_route' => {
        'configuration_id' => @configuration.id, 'selectors' => selectors
      }))
    end
    # All three fields are rendered empty only on the partial transfer. Completed intake uses Submission's full validation.
    %w[identifier email description].all? { |field| @input[field] == '' }
  end

  private

  def selected_route
    catalogue = JrcServiceDesk::Intake::Catalogue.new(@configuration.catalogue)
    JrcServiceDesk::Intake::Input.new(catalogue, classification: @configuration.mappings['classification'])
                                 .selection(@input).slice(*JrcServiceDesk::Intake::Mapping::SELECTORS, 'subject_label')
  rescue ArgumentError, KeyError
    nil
  end

  def apply_label(profile)
    title, color = LABELS[profile] || LABELS[profile.first(2)]
    return unless title

    definition = @conversation.account.labels.lock('FOR SHARE').find_by(title: title)
    return unless definition && definition.color.casecmp?(color) && !@conversation.label_list.include?(title)

    retained = @conversation.label_list - LABELS.values.map(&:first)
    @conversation.update!(label_list: retained + [title])
  end
end
