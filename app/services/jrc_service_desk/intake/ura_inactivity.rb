# frozen_string_literal: true

class JrcServiceDesk::Intake::UraInactivity
  CAUSE = 'ura_inactivity'
  DESCRIPTION = 'Atendimento do robô. O cliente ficou dez minutos sem interagir enquanto a URA aguardava uma resposta.'
  REASON = "Solucionado por inatividade. #{DESCRIPTION}".freeze
  FAQ_DESCRIPTION = 'Atendimento do robô. O cliente recebeu a orientação e escolheu encerrar o atendimento na URA.'
  FAQ_CAUSE = 'ura_faq_resolved'

  def self.enabled?(configuration, conversation)
    !configuration.current? && configuration.enabled? && configuration.remote_writes_enabled? &&
      configuration.account_id == conversation.account_id && configuration.inbox_id == conversation.inbox_id &&
      configuration.mappings.key?('ura_inactivity_test') &&
      JrcServiceDesk::Intake::UraInactivityScope.configuration_id(conversation) == configuration.id.to_s
  end

  def self.selected_contact?(conversation)
    config_id = JrcServiceDesk::Intake::UraInactivityScope.configuration_id(conversation)
    return false unless config_id

    config = JrcServiceDesk::IntakeConfiguration.find_by(id: config_id, account_id: conversation.account_id, inbox_id: conversation.inbox_id)
    config && enabled?(config, conversation)
  end

  def self.route!(value)
    route = JrcServiceDesk::Input.attributes(value, %w[entity_id type priority request_type_id category_id allow_uncategorized])
    raise ArgumentError if route.key?('allow_uncategorized') && [true, false].exclude?(route['allow_uncategorized'])
    raise ArgumentError unless route['type'] == 2 && route['priority'] == 2

    route['category_id'] = JrcServiceDesk::Input.id(route['category_id']) if route.key?('category_id')

    route.merge('entity_id' => JrcServiceDesk::Glpi::Identifiers.remote(route.fetch('entity_id')),
                'request_type_id' => JrcServiceDesk::Input.id(route.fetch('request_type_id')))
  end

  def self.classification_ready?(configuration)
    route = configuration.mappings.fetch('ura_inactivity_test')
    route['category_id'].present? || route['allow_uncategorized'] == true
  end

  def self.admit!(authority, conversation, args)
    AdmissionCommand.new(authority, conversation, args).call
  end

  def self.waiting_for_customer?(conversation)
    conversation.pending? && conversation.team_id.nil? && conversation.assignee_id.nil?
  end

  class AdmissionCommand
    def initialize(authority, conversation, args)
      @authority = authority
      @account = authority.account
      @conversation = conversation
      @args = args
    end

    def call
      @configuration = JrcServiceDesk::IntakeConfiguration.find_by!(
        id: @args.fetch('configuration_id'), revision: @args.fetch('configuration_revision'), account_id: @account.id,
        inbox_id: @conversation.inbox_id
      )
      raise Pundit::NotAuthorizedError unless eligible?

      # A new protocol claimed by the JRC menu clock has one owner until it closes.
      wait = @conversation.branef_attendances.open.first&.resolution
      raise Pundit::NotAuthorizedError if wait && (wait.key?('ura_wait') || wait.key?('native_menu_wait'))

      @member = @account.account_users.find_by!(user_id: @authority.user.id)
      @fingerprint = JrcServiceDesk::CanonicalJson.digest(@args)
      existing = JrcServiceDesk::IntakeDemand.find_by(account_id: @account.id, episode_key: @args.fetch('episode_key'))
      existing ? replay(existing) : create
    end

    private

    def eligible?
      JrcServiceDesk::Intake::UraInactivity.enabled?(@configuration, @conversation) &&
        JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(@conversation)
    end

    def replay(existing)
      identity = { conversation_id: @conversation.id, contact_id: @conversation.contact_id, intake_configuration_id: @configuration.id,
                   account_user_id: @member.id, fingerprint: @fingerprint }
      unless existing.source_context['ura_inactivity'] == true && existing.slice(*identity.keys) == identity.stringify_keys
        raise JrcServiceDesk::IdempotencyConflict
      end

      existing.receipt
    end

    def source_context
      incoming = @conversation.messages.incoming
      watermark = incoming.maximum(:id)
      latest = incoming.reorder(created_at: :desc, id: :desc).first
      raise Pundit::NotAuthorizedError unless JrcServiceDesk::Intake::UraInactivity.expired_input?(latest, @args['mirror'])

      context = JrcServiceDesk::OperationalContext.new(account: @account, user: @authority.user, account_user: @member)
      origin = JrcServiceDesk::Intake::Origin.capture(
        authority: @authority, context: context, conversation: @conversation, configuration: @configuration
      )
      attendance = @conversation.branef_attendances.open.first if JrcServiceDesk::BranefAttendance.enabled?(@conversation)
      origin.merge('ura_inactivity' => true, 'last_incoming_id' => watermark, 'control_revision' => @conversation.jrc_effect_control_revision,
                   'attendance_id' => attendance&.id, 'branef_protocol' => attendance&.protocol).compact
    end

    def create
      JrcServiceDesk::BranefResolution::Transcript.capture_bot!(@conversation)
      JrcServiceDesk::IntakeDemand.create!(
        account: @account, conversation: @conversation, inbox: @conversation.inbox, contact: @conversation.contact, account_user: @member,
        intake_configuration: @configuration, episode_key: @args.fetch('episode_key'), state: 'queued', normalized_input: {},
        fingerprint: @fingerprint, source_context: source_context
      ).receipt(created: true)
    end
  end

  def self.expired_input?(latest, mirror)
    return false unless latest
    return latest.created_at <= 10.minutes.ago unless mirror

    # The physical mirror may be persisted later than the inbound in the Broker.
    latest.content_attributes['jrc_broker_message_id'] == mirror.fetch('id') &&
      mirror.fetch('admitted_at_ms') <= (10.minutes.ago.to_r * 1000).floor
  end

  def initialize(demand)
    @demand = demand
  end

  def deliver!
    return deliver_with_origin unless @demand.source_context.key?('native_run_id')

    JrcFlows::OwnershipGuard.with_local(@demand.account_id, @demand.inbox_id, path: 'native-ura-inactivity', reference: "intake/#{@demand.id}") do
      deliver_with_origin
    end
  rescue JrcFlows::OwnershipGuard::Closed
    return @demand.receipt unless %w[queued sending].include?(@demand.reload.state)
    return finish('indeterminate', 'ura_ownership_changed') if @demand.state == 'sending' && !@demand.remote_id

    finish_failure('ura_ownership_changed')
  end

  private

  def deliver_with_origin
    @route = self.class.route!(@demand.intake_configuration.mappings.fetch('ura_inactivity_test'))
    return finish_failure('ura_template_requires_classification') unless self.class.classification_ready?(@demand.intake_configuration)

    @destination = @demand.source_context.slice('connection_id', 'connection_version').merge('entity_id' => @route.fetch('entity_id'))
    create_and_solve(template_version!)
  rescue Pundit::NotAuthorizedError, ActiveRecord::RecordNotFound
    finish_failure('intake_not_authorized')
  rescue JrcServiceDesk::Glpi::Error => e
    finish_failure(e.code)
  rescue ArgumentError, KeyError
    finish_failure('ura_mapping_invalid')
  end

  def create_and_solve(template_version)
    @demand.update!(state: 'sending')
    @command = JrcServiceDesk::Glpi::AutomationCommand.new(authorizer: -> { access! })
    ticket = @command.create(
      user_context: access!.context.to_h, destination: @destination, attributes: creation_attributes,
      idempotency_key: "intake/#{@demand.episode_key}/ticket", template_version: template_version
    )
    record_stage('ticket', ticket)
    return finish(ticket[:state] == 'rejected' ? 'rejected' : 'indeterminate', ticket[:error_code]) unless ticket[:state] == 'succeeded'

    @demand.update!(remote_id: JrcServiceDesk::Input.id(ticket.fetch(:remote_id)))
    solve(ticket_reference)
  end

  def creation_attributes
    protocol = @demand.source_context['branef_protocol']
    title = "Atendimento pela URA - #{@demand.episode_key}"
    title = "[#{protocol}] #{title}" if protocol
    attendance = @demand.conversation.branef_attendances.find_by(id: @demand.source_context['attendance_id'])
    content = ["Protocolo #{protocol || @demand.episode_key}. #{faq? ? FAQ_DESCRIPTION : DESCRIPTION}", attendance&.transcript.presence]
              .compact.join("\n\n")
    ticket_fields.merge('name' => title, 'content' => content)
  end

  def ticket_reference
    identity = { 'account_id' => @demand.account_id, 'itemtype' => 'Ticket', 'remote_id' => @demand.remote_id }
    JrcServiceDesk::Glpi::Reference.new(@destination.except('connection_version').merge(identity))
  end

  def solve(reference)
    before = source!(reference)
    return finish('partial', 'ura_route_changed') unless ticket_fields.all? { |key, value| before.fetch(key).to_i == value }

    record_link!(reference)
    result = @command.call(
      user_context: access!.context.to_h, reference: reference.values, operation: 'ticket.solve',
      attributes: { 'content' => faq? ? FAQ_DESCRIPTION : REASON },
      expected_version: before.fetch('date_mod'), idempotency_key: "intake/#{@demand.episode_key}/ura_solution"
    )
    record_stage('solution', result)
    return finish('partial', result[:error_code]) unless result[:state] == 'succeeded'
    return finish('partial', 'ura_solution_unconfirmed') unless solution_confirmed?(source!(reference))

    confirm
  end

  def solution_confirmed?(ticket)
    ticket['status'].to_i == 5 && (!@route['category_id'] || ticket['itilcategories_id'].to_i == @route['category_id'])
  end

  def confirm
    @demand.conversation.with_lock do
      identity = access!.context.to_h
      attendance = completed_attendance
      @demand.update!(state: 'confirmed', completion_cause: faq? ? FAQ_CAUSE : CAUSE, completed_at: Time.current, error_code: nil)
      JrcServiceDesk::NativeExecutionContext.with(identity) do
        if attendance && @demand.source_context.key?('native_run_id')
          @demand.conversation.resolve_branef_attendance!(attendance)
        else
          attendance&.save!
          @demand.conversation.resolved!
        end
      end
    end
    @demand.receipt
  end

  def completed_attendance
    id = @demand.source_context['attendance_id']
    return unless id

    attendance = @demand.conversation.branef_attendances.open.find(id)
    resolution = attendance.resolution.merge('ura_completion_cause' => faq? ? FAQ_CAUSE : CAUSE)
    attendance.assign_attributes(state: 'confirmed', closed_at: Time.current, remote_id: @demand.remote_id,
                                 last_message_id: @demand.source_context.fetch('last_incoming_id'), resolution: resolution)
    attendance
  end

  def finish_failure(code) = finish(@demand.remote_id ? 'partial' : 'rejected', code)

  def faq? = @demand.source_context['ura_disposition'] == 'faq'

  def ticket_fields
    { 'type' => @route.fetch('type'), 'priority' => @route.fetch('priority'), 'requesttypes_id' => @route.fetch('request_type_id'),
      'itilcategories_id' => @route['category_id'] }.compact
  end

  def template_version!
    access = access!
    JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      filters = @route.slice('entity_id', 'type', 'category_id')
      form = JrcServiceDesk::Glpi::TicketForm.new.call(access: access, client: client, filters: filters)
      omitted = %w[_groups_id_assign slas_id_tto slas_id_ttr]
      omitted << 'itilcategories_id' if unclassified_template?(form)
      if !form.fetch(:supported) || form.fetch(:required).intersect?(omitted)
        raise JrcServiceDesk::Glpi::Error.new('ura_template_requires_classification', 422)
      end

      form.fetch(:version)
    end
  end

  def unclassified_template?(form)
    !@route['category_id'] && !form.fetch(:predefined).fetch('itilcategories_id', 0).to_i.positive?
  end

  def access! = JrcServiceDesk::Intake::UraInactivityAccess.new(@demand, @destination).authorize!

  def record_link!(reference)
    access = access!
    record = JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      reference.record!(access: access, client: client, operational: true)
    end
    member = access!.context.account_user
    link = JrcServiceDesk::GlpiReferenceLink.find_or_create_by!(
      account: @demand.account, conversation: @demand.conversation, glpi_reference: record, unit_id: record.unit_id, account_user: member
    )
    record_stage('link', id: link.id.to_s, state: 'succeeded')
  end

  def source!(ref)
    access = access!
    JrcServiceDesk::Glpi::Client.new(access.connection).session { |client| ref.authorize!(access: access, client: client, operational: true) }
  end

  def record_stage(name, result)
    @demand.update!(delivery_receipts: @demand.delivery_receipts.merge(name => result.stringify_keys.slice('id', 'state', 'error_code')))
  end

  def finish(state, code)
    @demand.update!(state: state, error_code: code)
    @demand.receipt
  end
end
