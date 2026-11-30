# frozen_string_literal: true

class JrcServiceDesk::Intake::UraInactivity
  CAUSE = 'ura_inactivity'
  DESCRIPTION = 'O cliente ficou dez minutos sem interagir enquanto a URA aguardava uma resposta.'
  REASON = "Solucionado por inatividade. #{DESCRIPTION}"

  def self.enabled?(configuration, conversation)
    !configuration.current? && configuration.enabled? && configuration.remote_writes_enabled? &&
      configuration.mappings.key?('ura_inactivity_test') &&
      ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] == [conversation.account_id, conversation.inbox_id, configuration.id, conversation.contact_id].join('/')
  end

  def self.selected_contact?(conversation)
    account_id, inbox_id, configuration_id, contact_id = ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'].to_s.split('/')
    return false unless [account_id, inbox_id, contact_id] == [conversation.account_id, conversation.inbox_id, conversation.contact_id].map(&:to_s)

    config = JrcServiceDesk::IntakeConfiguration.find_by(id: configuration_id, account_id: account_id, inbox_id: inbox_id)
    config && enabled?(config, conversation)
  end

  def self.route!(value)
    route = JrcServiceDesk::Input.attributes(value, %w[entity_id type priority request_type_id])
    raise ArgumentError unless route.keys.sort == %w[entity_id priority request_type_id type] && route['type'] == 2 && route['priority'] == 2

    route.merge('entity_id' => JrcServiceDesk::Glpi::Identifiers.remote(route.fetch('entity_id')),
                'request_type_id' => JrcServiceDesk::Input.id(route.fetch('request_type_id')))
  end

  def self.admit!(authority, conversation, args)
    account = authority.account
    config = JrcServiceDesk::IntakeConfiguration.find_by!(id: args.fetch('configuration_id'), account_id: account.id,
      inbox_id: conversation.inbox_id, revision: args.fetch('configuration_revision'))
    raise Pundit::NotAuthorizedError unless enabled?(config, conversation) && conversation.pending? && !conversation.team_id && !conversation.assignee_id

    member = account.account_users.find_by!(user_id: authority.user.id)
    context = JrcServiceDesk::OperationalContext.new(account: account, user: authority.user, account_user: member)
    key = args.fetch('episode_key')
    fingerprint = JrcServiceDesk::CanonicalJson.digest(args)
    existing = JrcServiceDesk::IntakeDemand.find_by(account_id: account.id, episode_key: key)
    if existing
      valid = existing.source_context['ura_inactivity'] == true && existing.conversation_id == conversation.id && existing.contact_id == conversation.contact_id &&
              existing.intake_configuration_id == config.id && existing.account_user_id == member.id && existing.fingerprint == fingerprint
      raise JrcServiceDesk::IdempotencyConflict unless valid

      return existing.receipt
    end
    incoming = conversation.messages.incoming
    last_incoming_id = incoming.maximum(:id)
    latest = incoming.reorder(created_at: :desc, id: :desc).first
    raise Pundit::NotAuthorizedError unless expired_input?(latest, args['mirror'])
    origin = JrcServiceDesk::Intake::Origin.capture(authority: authority, context: context, conversation: conversation, configuration: config)
    JrcServiceDesk::IntakeDemand.create!(
      account: account, conversation: conversation, inbox: conversation.inbox, contact: conversation.contact, account_user: member,
      intake_configuration: config, episode_key: key, state: 'queued', normalized_input: {},
      fingerprint: fingerprint, source_context: origin.merge(
        'ura_inactivity' => true, 'last_incoming_id' => last_incoming_id, 'control_revision' => conversation.jrc_effect_control_revision
      )
    ).receipt(created: true)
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
    @route = self.class.route!(@demand.intake_configuration.mappings.fetch('ura_inactivity_test'))
    @destination = @demand.source_context.slice('connection_id', 'connection_version').merge('entity_id' => @route.fetch('entity_id'))
    form_version = template_version!
    @demand.update!(state: 'sending')
    @command = JrcServiceDesk::Glpi::AutomationCommand.new(authorizer: -> { access! })
    ticket = @command.create(user_context: access!.context.to_h, destination: @destination,
      attributes: { 'name' => "Atendimento pela URA - #{@demand.episode_key}", 'content' => "Protocolo #{@demand.episode_key}. #{DESCRIPTION}",
                    'type' => @route.fetch('type'), 'priority' => @route.fetch('priority'), 'requesttypes_id' => @route.fetch('request_type_id') },
      idempotency_key: "intake/#{@demand.episode_key}/ticket", template_version: form_version)
    record_stage('ticket', ticket)
    return finish(ticket[:state] == 'rejected' ? 'rejected' : 'indeterminate', ticket[:error_code]) unless ticket[:state] == 'succeeded'

    @demand.update!(remote_id: JrcServiceDesk::Input.id(ticket.fetch(:remote_id)))
    ref = JrcServiceDesk::Glpi::Reference.new(@destination.except('connection_version').merge(
      'account_id' => @demand.account_id, 'itemtype' => 'Ticket', 'remote_id' => @demand.remote_id
    ))
    before = source!(ref)
    return finish('partial', 'ura_route_changed') unless %w[type priority requesttypes_id].all? { |key| before.fetch(key).to_i == ticket_fields[key] }

    record_link!(ref)
    result = @command.call(user_context: access!.context.to_h, reference: ref.values, operation: 'ticket.solve',
      attributes: { 'content' => REASON }, expected_version: before.fetch('date_mod'), idempotency_key: "intake/#{@demand.episode_key}/ura_solution")
    record_stage('solution', result)
    return finish('partial', result[:error_code]) unless result[:state] == 'succeeded'
    return finish('partial', 'ura_solution_unconfirmed') unless source!(ref)['status'].to_i == 5

    @demand.conversation.with_lock do
      identity = access!.context.to_h
      @demand.update!(state: 'confirmed', completion_cause: CAUSE, completed_at: Time.current, error_code: nil)
      JrcServiceDesk::NativeExecutionContext.with(identity) { @demand.conversation.resolved! }
    end
    @demand.receipt
  rescue Pundit::NotAuthorizedError, ActiveRecord::RecordNotFound
    finish(@demand.remote_id ? 'partial' : 'rejected', 'intake_not_authorized')
  rescue JrcServiceDesk::Glpi::Error => e
    finish(@demand.remote_id ? 'partial' : 'rejected', e.code)
  rescue ArgumentError, KeyError
    finish(@demand.remote_id ? 'partial' : 'rejected', 'ura_mapping_invalid')
  end

  private

  def ticket_fields
    { 'type' => @route.fetch('type'), 'priority' => @route.fetch('priority'), 'requesttypes_id' => @route.fetch('request_type_id') }
  end

  def template_version!
    access = access!
    JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      form = JrcServiceDesk::Glpi::TicketForm.new.call(access: access, client: client, filters: {
        'entity_id' => @route.fetch('entity_id'), 'type' => @route.fetch('type'), 'category_id' => 0
      })
      omitted = %w[itilcategories_id _groups_id_assign slas_id_tto slas_id_ttr]
      if !form.fetch(:supported) || (form.fetch(:required) & omitted).any?
        raise JrcServiceDesk::Glpi::Error.new('ura_template_requires_classification', 422)
      end
      form.fetch(:version)
    end
  end

  def access!
    conversation = @demand.conversation.reload
    origin = @demand.source_context
    valid = self.class.enabled?(@demand.intake_configuration.reload, conversation) &&
            conversation.jrc_effect_control_revision == origin.fetch('control_revision') && conversation.messages.incoming.maximum(:id) == origin.fetch('last_incoming_id')
    raise Pundit::NotAuthorizedError unless valid

    identity = JrcServiceDesk::Intake::Origin.new(@demand).authorize!
    access = JrcServiceDesk::Glpi::Destination.new(@destination).access!(identity)
    raise Pundit::NotAuthorizedError unless access.context.capability?(:conversations_link)

    access
  end

  def record_link!(reference)
    access = access!
    record = JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      reference.record!(access: access, client: client, operational: true)
    end
    member = access!.context.account_user
    link = JrcServiceDesk::GlpiReferenceLink.find_or_create_by!(account: @demand.account, conversation: @demand.conversation,
      glpi_reference: record, unit_id: record.unit_id, account_user: member)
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
