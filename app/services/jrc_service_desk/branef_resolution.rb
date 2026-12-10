# frozen_string_literal: true

module JrcServiceDesk::BranefResolution
  class Invalid < StandardError; end
  class IntakePending < StandardError; end

  class Request
    def initialize(conversation, member)
      @conversation = conversation
      @member = member
      @identity = { account: conversation.account, user: member.user, account_user: member }
      @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
      raise Pundit::NotAuthorizedError unless @access.connection.primary_source? && @access.context.capability?(:conversations_link)
    end

    def preview
      attendance = @conversation.branef_attendances.open.first
      demand, link = existing(attendance)
      config = configuration!
      classified = demand.present? && !demand.source_context['ura_inactivity']
      captured = attendance&.resolution&.fetch('ura_route', nil)
      selection = if classified
                    demand.normalized_input if demand.intake_configuration_id == config.id
                  elsif captured && captured['configuration_id'] == config.id
                    captured['selectors']
                  end
      routes = choices(config, link)
      index = selected_index(config, selection, routes)
      { enabled: true, protocol: attendance&.protocol, configuration_id: config.id, linked: classified, category_context: selection,
        subject: classified ? demand.normalized_input['subject_label'] : (selection['subject_label'] if index),
        route_index: index, routes: classified ? routes.select { |row| row[:index] == index } : routes }
    end

    def close(params)
      @conversation.with_lock('FOR NO KEY UPDATE') do
        attendance = @conversation.branef_attendances.open.first
        if @conversation.resolved?
          return @conversation.branef_attendances.where.not(closed_at: nil).order(id: :desc).first! unless attendance

          raise Invalid, 'conversation_changed'
        end

        attendance ||= start_legacy_attendance
        raise Invalid, 'ticket_delivery_pending' if %w[queued needs_attention].include?(attendance.state)
        config = configuration!
        demand, link = existing(attendance)
        selection = attendance.resolution.slice('ura_wait', 'native_menu_wait').merge(select_route(params, config, demand, link))
        last_id = @conversation.messages.maximum(:id)
        first_id = attendance.resolution['intent'] == 'plan' && attendance.state == 'confirmed' ? attendance.last_message_id + 1 : attendance.first_message_id
        attendance.assign_attributes(closed_at: Time.current, last_message_id: last_id, account_user: @member,
                                     resolution: selection, transcript: history(first_id, last_id), state: 'queued')
        @conversation.resolve_branef_attendance!(attendance)
        attendance
      end
    end

    def submit(params)
      intent = params[:intent].to_s
      raise Invalid, 'invalid_ticket_intent' unless %w[plan resolve].include?(intent)
      return close(params) if intent == 'resolve'

      @conversation.with_lock('FOR NO KEY UPDATE') do
        raise Invalid, 'conversation_changed' if @conversation.resolved?

        attendance = @conversation.branef_attendances.open.first || start_legacy_attendance
        return attendance if attendance.resolution['intent'] == 'plan' && %w[queued confirmed needs_attention].include?(attendance.state)
        raise Invalid, 'ticket_delivery_pending' if %w[queued needs_attention].include?(attendance.state)

        demand, link = existing(attendance)
        last_id = @conversation.messages.maximum(:id)
        selection = attendance.resolution.slice('ura_wait', 'native_menu_wait').merge(select_route(params, configuration!, demand, link))
        attendance.update!(last_message_id: last_id, account_user: @member, resolution: selection,
                           transcript: history(attendance.first_message_id, last_id), state: 'queued')
        attendance
      end
    end

    private

    def configuration!
      @configuration ||= JrcServiceDesk::IntakeConfiguration.find_by(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
                                                                    current: true, enabled: true, remote_writes_enabled: true) ||
                         raise(Invalid, 'intake_not_ready')
    end

    def start_legacy_attendance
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
        previous_ids = @conversation.branef_attendances.where('id < ?', attendance.id).where.not(remote_id: nil).select(:remote_id)
        links = links.where(created_at: first..).where.not(JrcServiceDesk::GlpiReference.table_name => { remote_id: previous_ids })
      end
      demands = intake.limit(2).to_a
      references = links.limit(2).map(&:glpi_reference)
      raise Invalid, 'ambiguous_ticket' if demands.many? || references.many?
      if demands.first && references.first && demands.first.remote_id != references.first.remote_id
        raise Invalid, 'ambiguous_ticket'
      end

      [demands.first, references.first]
    end

    def choices(config, link)
      entity_ids = @access.entity_ids.to_set
      config.mappings.fetch('routes').each_with_index.filter_map do |route, index|
        next unless route_allowed?(route, link, entity_ids)

        { index: index, label: route_label(config, route), selectors: route.slice(*JrcServiceDesk::Intake::Mapping::SELECTORS),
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
      entity = route['entity_id'].to_i
      route['system'] != 'pgls' && route['category_id'].to_i.positive? && entity_ids.include?(entity) &&
        (!link || link.entity_id == entity)
    end

    def route_label(config, route)
      route_facets(config, route).values.compact.join(' · ')
    end

    def route_facets(config, route)
      system = config.catalogue.fetch('systems').find { |row| row['code'] == route['system'] }
      reason = system.fetch('reasons').find { |row| row['code'] == route['reason'] }
      subject = reason.fetch('subjects').find { |row| row['code'] == route['subject'] }
      location = system.fetch('locations').find { |row| row['code'] == route['location'] }
      profile = system.fetch('profiles').find { |row| row['code'] == route['profile'] }
      { 'system' => system.fetch('label'), 'location' => location.fetch('label'), 'profile' => profile&.fetch('label'),
        'reason' => reason.fetch('label'), 'subject' => subject.fetch('label'), 'severity' => route['severity'] }
    end

    def select_route(params, config, demand, link)
      raise Invalid, 'configuration_changed' unless params[:configuration_id].to_s == config.id.to_s

      selection = { 'configuration_id' => config.id, 'connection_id' => @access.connection.id,
                    'connection_version' => @access.connection.lock_version, 'subject' => params[:subject].to_s.squish.first(200),
                    'solution' => params[:solution].to_s.strip.first(2_000).presence, 'demand_id' => demand&.id,
                    'reference_id' => link&.id, 'intent' => params[:intent] }.compact
      return selection if demand && !demand.source_context['ura_inactivity']

      index = Integer(params[:route_index].to_s, 10, exception: false)
      route = config.mappings.fetch('routes')[index] if index && index >= 0
      raise Invalid, 'category_required' unless route && route_allowed?(route, link, @access.entity_ids)
      raise Invalid, 'subject_required' if selection['subject'].blank?

      selection.merge('route_index' => index)
    end

    def history(first_id, last_id)
      @conversation.messages.where(id: first_id..last_id, private: false, message_type: [:incoming, :outgoing, :template])
                   .order(:id).includes(:sender, :attachments).map do |message|
        role = message.incoming? ? 'Cliente' : (message.sender_type == 'User' ? 'Atendente' : 'Automação')
        name = message.sender&.try(:name).to_s.squish.presence
        text = ActionView::Base.full_sanitizer.sanitize(message.content.to_s)
        text = [text.presence, ('[Anexo]' if message.attachments.any?), satisfaction(message)].compact.join(' ')
        next if text.blank?

        "[#{message.created_at.iso8601}] #{[role, name].compact.join(' · ')}: #{text}"
      end.compact.join("\n").presence || 'Atendimento registrado no JRC Conversas.'
    end

    def satisfaction(message)
      return unless message.input_csat?

      response = message.content_attributes.dig('submitted_values', 'csat_survey_response')
      return unless response.is_a?(Hash) && response['rating'].present?

      feedback = ActionView::Base.full_sanitizer.sanitize(response['feedback_message'].to_s)
      "[Resposta do cliente à pesquisa: #{response['rating']} #{feedback}]"
    end
  end
end
