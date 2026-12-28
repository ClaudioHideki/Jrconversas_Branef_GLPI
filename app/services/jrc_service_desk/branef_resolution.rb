# frozen_string_literal: true

module JrcServiceDesk::BranefResolution
  class Invalid < StandardError; end
  class IntakePending < StandardError; end

  class Request
    include RequesterSelection
    include ReopenedConversation

    def initialize(conversation, member)
      @conversation = conversation
      @member = member
      @identity = { account: conversation.account, user: member.user, account_user: member }
      @access = JrcServiceDesk::BranefResolution::Permission.access!(@identity)
    end

    def preview
      attendance = @conversation.branef_attendances.open.first
      reopened = reopened_preview(attendance)
      return reopened if reopened

      demand, link = existing(attendance)
      config = configuration!
      classified = demand.present? && !demand.source_context['ura_inactivity']
      selection = preview_selection(config, attendance, classified ? demand : nil)
      routes = choices(config, link)
      index = selected_index(config, selection, routes)
      { **requester_preview(attendance),
        enabled: true, configuration_id: config.id, linked: classified, category_context: selection,
        subject: classified ? demand.normalized_input['subject_label'] : (selection['subject_label'] if index),
        route_index: index, routes: classified ? routes.select { |row| row[:index] == index } : routes }
    end

    def close(params)
      @conversation.with_lock('FOR NO KEY UPDATE') do
        attendance = @conversation.branef_attendances.open.first
        verify_protocol!(attendance, params) if attendance
        if @conversation.resolved?
          next @conversation.branef_attendances.where.not(closed_at: nil).order(id: :desc).first! unless attendance

          raise Invalid, 'conversation_changed'
        end

        attendance ||= start_legacy_attendance
        delivery_ready!(attendance)
        raise Invalid, 'n3_pending' if attendance.resolution['n3_group_id'] && !attendance.resolution['n3_return']

        stage_attendance(attendance, params, closing: true)
        @conversation.resolve_branef_attendance!(attendance)
        attendance
      end
    end

    def submit(params)
      intent = params[:intent].to_s
      return finish_reopened(params[:protocol]) if intent == 'finish_reopened'

      raise Invalid, 'invalid_ticket_intent' unless %w[plan resolve].include?(intent)
      return close(params) if intent == 'resolve'

      @conversation.with_lock('FOR NO KEY UPDATE') do
        raise Invalid, 'conversation_changed' if @conversation.resolved?

        attendance = @conversation.branef_attendances.open.first || start_legacy_attendance
        verify_protocol!(attendance, params)
        JrcServiceDesk::BranefResolution::Recovery.new(attendance, @identity).prepare!
        next attendance if planned_receipt?(attendance)

        delivery_ready!(attendance)
        stage_attendance(attendance, params, closing: false)
        TicketCycle.snooze(@conversation, attendance)
        attendance.save! if attendance.changed?
        attendance
      end
    end

    private

    def preview_selection(config, attendance, demand)
      if demand
        return unless demand.intake_configuration_id == config.id

        return demand.normalized_input
      end

      captured = attendance&.resolution&.fetch('ura_route', nil)
      captured['selectors'] if captured && captured['configuration_id'] == config.id
    end

    def delivery_ready!(attendance)
      raise Invalid, 'ticket_delivery_pending' if %w[queued needs_attention].include?(attendance.state)
    end

    def planned_receipt?(attendance)
      attendance.resolution['intent'] == 'plan' && %w[queued confirmed needs_attention].include?(attendance.state)
    end

    def stage_attendance(attendance, params, closing:)
      first_id = if closing && attendance.resolution['intent'] == 'plan' && attendance.state == 'confirmed'
                   attendance.last_message_id + 1
                 else
                   attendance.first_message_id
                 end
      last_id = @conversation.messages.maximum(:id)
      transcript = JrcServiceDesk::BranefResolution::Transcript.new(attendance).human(first_id: first_id, last_id: last_id)
      attendance.assign_attributes(last_message_id: last_id, account_user: @member, state: 'queued',
                                   resolution: resolution_selection(attendance, params), transcript: transcript)
      attendance.closed_at = Time.current if closing
    end

    def resolution_selection(attendance, params)
      demand, link = existing(attendance)
      selection = select_route(params, configuration!, demand, link)
      requester_selection!(selection, attendance, params) if escalation_enabled?
      attendance.resolution.slice('ura_wait', 'native_menu_wait', 'recovery', 'human_handoff', 'reconciliation', 'n3_return',
                                  'automatic_labels', 'requester_document')
                .merge(selection)
    end

    def configuration!
      @configuration ||= JrcServiceDesk::IntakeConfiguration.find_by(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
                                                                    current: true, enabled: true, remote_writes_enabled: true) ||
                         raise(Invalid, 'intake_not_ready')
    end

    def start_legacy_attendance
      raise Invalid, 'conversation_changed' if @conversation.branef_attendances.exists? || escalation_enabled?

      message = @conversation.messages.incoming.where(private: false).order(:id).first
      raise Invalid, 'no_incoming_message' unless message

      @conversation.branef_attendances.create!(first_message_id: message.id)
    end

    def existing(attendance)
      intake = JrcServiceDesk::IntakeDemand.where(account_id: @conversation.account_id, conversation_id: @conversation.id)
      links = JrcServiceDesk::GlpiReferenceLink.where(account_id: @conversation.account_id, conversation_id: @conversation.id)
                                               .joins(:glpi_reference).where(JrcServiceDesk::GlpiReference.table_name => { itemtype: 'Ticket' })
      if attendance
        previous_close = @conversation.branef_attendances.where('id < ?', attendance.id).maximum(:closed_at)
        first = previous_close || @conversation.messages.find_by(id: attendance.first_message_id)&.created_at || attendance.created_at
        intake = intake.where(created_at: first..)
        links = current_links(links, attendance, first)
      end
      demands = intake.limit(2).to_a
      references = links.limit(2).map(&:glpi_reference)
      raise Invalid, 'ambiguous_ticket' if demands.many? || references.many?
      if demands.first && references.first && demands.first.remote_id != references.first.remote_id
        raise Invalid, 'ambiguous_ticket'
      end

      [demands.first, references.first]
    end

    # A delayed GLPI link can be written after the next customer message.
    def current_links(links, attendance, first)
      history = @conversation.branef_attendances.where('id < ?', attendance.id)
      prior = JrcServiceDesk::IntakeDemand.where(conversation: @conversation, account_id: @conversation.account_id)
                                         .where("source_context->>'attendance_id' IN (?)", history.select('id::text'))
      table = JrcServiceDesk::GlpiReference.table_name
      links.where(created_at: first..).where.not(table => { remote_id: history.where.not(remote_id: nil).select(:remote_id) })
           .where.not(table => { remote_id: prior.where.not(remote_id: nil).select(:remote_id) })
    end

    def choices(config, link)
      entity_ids = @access.entity_ids.to_set
      entity_ids.select! { |entity| JrcServiceDesk::BranefResolution::Permission.entity_allowed?(@access, entity) }
      config.mappings.fetch('routes').each_with_index.filter_map do |route, index|
        next unless route_in_scope?(route, link, entity_ids)

        { index: index, label: route_label(config, route), entity_id: route.fetch('entity_id'), priority: route['priority'],
          email_optional: anonymous_requester?(route), selectors: route.slice(*JrcServiceDesk::Intake::Mapping::SELECTORS),
          facets: route_facets(config, route) }
      end
    end

    def selected_index(config, selection, choices)
      return unless selection

      keys = JrcServiceDesk::Intake::Mapping::SELECTORS
      indices = config.mappings.fetch('routes').each_index.select do |index|
        config.mappings['routes'][index].values_at(*keys) == selection.values_at(*keys)
      end
      indices.first if indices.one? && choices.any? { |choice| choice[:index] == indices.first }
    end

    def route_allowed?(route, link, entity_ids)
      route_in_scope?(route, link, entity_ids) &&
        JrcServiceDesk::BranefResolution::Permission.entity_allowed?(@access, route['entity_id'].to_i)
    end

    def route_in_scope?(route, link, entity_ids)
      entity = route['entity_id'].to_i
      %w[pgls pgsl].exclude?(route['system'].to_s.strip.downcase) && route['category_id'].to_i.positive? && entity_ids.include?(entity) &&
        (!link || link.entity_id == entity)
    end

    def route_label(config, route)
      route_facets(config, route).values.compact.join(' · ')
    end

    def route_facets(config, route)
      JrcServiceDesk::BranefResolution::CategoryChoices.new(config).facets(route)
    end

    def select_route(params, config, demand, link)
      raise Invalid, 'configuration_changed' unless params[:configuration_id].to_s == config.id.to_s

      selection = selection_attributes(params, config, demand, link)
      return selection if demand && !demand.source_context['ura_inactivity']

      index = Integer(params[:route_index].to_s, 10, exception: false)
      route = config.mappings.fetch('routes')[index] if index && index >= 0
      raise Invalid, 'category_required' unless route && route_allowed?(route, link, @access.entity_ids)
      raise Invalid, 'subject_required' if selection['subject'].blank?

      selectors = route.slice(*JrcServiceDesk::Intake::Mapping::SELECTORS).merge('subject_label' => selection['subject'])
      selection.merge('route_index' => index, 'ura_route' => { 'configuration_id' => config.id, 'selectors' => selectors })
    end

    def selection_attributes(params, config, demand, link)
      { 'configuration_id' => config.id, 'connection_id' => @access.connection.id,
        'connection_version' => @access.connection.lock_version, 'subject' => params[:subject].to_s.squish.first(200),
        'solution' => params[:solution].to_s.strip.first(2_000).presence, 'demand_id' => demand&.id,
        'reference_id' => link&.id, 'intent' => params[:intent] }.compact
    end
  end
end
