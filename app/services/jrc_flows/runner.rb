class JrcFlows::Runner
  def initialize(run)
    @run = run
    @flow = run.flow
    @conversation = run.conversation
    @account = run.account
  end

  # Consistent lock order serializes incoming messages, timers and human takeover.
  def perform(message: nil, wake_version: nil)
    JrcRelationship::PlaybookFlowContinuation.perform(@run, message: message) do |authorized_message|
      perform_native(message: authorized_message || message, wake_version: wake_version)
    end
  end

  private

  def perform_native(message: nil, wake_version: nil)
    previous_actor = Current.executed_by
    return JrcFlows::WorkflowRunner.new(@run).perform(message: message) if @flow.engine == 'workflow'

    @conversation.with_lock do
      @run.with_lock do
        JrcFlowRun.transaction(requires_new: true) { perform_locked(message, wake_version) }
      rescue StandardError => e
        trace = @run.trace
        @run.reload.update!(status: 'failed', trace: trace, error: JrcRelationship::PlaybookFlowContinuation.error_message(@run, e),
                            finished_at: Time.current, wake_at: nil)
        Rails.logger.warn("JRC Flows run=#{@run.id} failed: #{e.class}")
      end
    end
    @run
  ensure
    # Keep the actor until the outer transaction's after_commit callbacks finish.
    Current.executed_by = previous_actor
  end

  def perform_locked(message, wake_version)
    return unless %w[running waiting delayed].include?(@run.status)
    return pause!('Fluxo desativado ou responsável sem acesso.') unless authorized?
    return pause!('Atendimento assumido por pessoa ou outro robô.') if human_owned?
    return if message && message.id <= @run.last_message_id
    return if wake_version && (wake_version != @run.wake_version || @run.wake_at.nil? || @run.wake_at > Time.current)
    return if !message && wake_version.nil? && @run.status != 'running'

    Current.executed_by = @run
    if message
      @run.last_message_id = message.id
      @run.variables['message'] = message.content.to_s.first(10_000)
      if @run.status == 'delayed'
        return pause!('Sequência interrompida: cliente respondeu.') if @run.settings.fetch('stop_on_reply', true)

        @run.save!
        return
      end
      return if @run.status == 'waiting' && consume_input(message) == :waiting
    elsif wake_version
      advance!(@run.status == 'waiting' ? 'timeout' : 'next')
    end
    @run.status = 'running'
    @run.wake_at = nil
    @run.wake_version += 1
    execute
  end

  def authorized?
    @flow.reload.status == 'active' && @flow.lock_version == @run.settings['_flow_version'] && JrcFlows::Access.enabled?(@account.reload) &&
      @account.account_users.exists?(user_id: @flow.created_by_id, role: 'administrator')
  end

  def human_owned?
    @conversation.assignee_agent_bot_id.present? || JrcFlows::Access.inbox_bot_owned?(@conversation) ||
      (@run.settings.fetch('pause_on_agent', true) && @conversation.assignee_id.present?) ||
      (@run.settings.fetch('pause_on_team', false) && @conversation.team_id.present?) ||
      @conversation.messages.outgoing.where(sender_type: 'User', private: false).where('created_at > ?', @run.created_at).exists?
  end

  def pause!(reason)
    @run.update!(status: 'paused', error: reason, wake_at: nil, finished_at: Time.current)
  end

  def node
    @run.graph.fetch('nodes').find { |item| item['id'] == @run.node_id }
  end

  def evaluator
    JrcFlows::Evaluator.new(@run.variables)
  end

  def advance!(port = 'next')
    edge = @run.graph.fetch('edges').find { |item| item['source'] == @run.node_id && item['port'] == port }
    @run.node_id = edge&.fetch('target')
  end

  def consume_input(message)
    return consume_branef_input(message) if branef? && JrcFlows::BranefUraNodes::WAITS.include?(node['type'])

    data = node.fetch('data')
    @run.variables[data.fetch('variable')] = @run.variables['message']
    advance!
  end

  def execute
    synchronous_steps = 0
    while (current = authorized_node)
      @run.steps += 1
      synchronous_steps += 1
      raise 'Limite de execução excedido.' if synchronous_steps > (branef? ? 2048 : 200) || @run.steps > (branef? ? 10_000 : 200)

      @run.trace = (@run.trace + [{ node_id: current['id'], label: current['label'], type: current['type'], at: Time.current.iso8601 }]).last(200)
      type, data = current.values_at('type', 'data')
      if JrcFlows::BranefUraNodes::TYPES.include?(type)
        raise 'Perfil da URA Branef inválido.' unless branef?
        return wait_for_branef_input(current) if JrcFlows::BranefUraNodes::WAITS.include?(type)

        port = case type
               when 'branef_field' then JrcFlows::BranefUraNodes.field(data, @run.variables)
               when 'branef_schedule' then JrcFlows::BranefUraNodes.open?(data) ? 'open' : 'closed'
               else 'next'
               end
        advance!(port)
        next
      end
      case type
      when 'input' then return wait!(data.fetch('timeout').to_i, 'waiting')
      when 'delay' then return wait!(data.fetch('seconds').to_i, 'delayed')
      when 'condition', 'switch'
        advance!(evaluator.port(current))
        next
      when 'end'
        @run.node_id = nil
        break
      when 'start'
        # The trigger is checked by DispatchJob.
      else
        result = JrcFlows::Actions.new(@run).execute(type, data)
        return if result == JrcRelationship::PlaybookFlowWebhookJournal::PENDING && JrcRelationship::PlaybookFlowContinuation.managed?(@run)

        if JrcFlows::Definition::TERMINAL.include?(type)
          @run.node_id = nil
          break
        end
      end
      advance!
    end
    @run.update!(status: 'completed', finished_at: Time.current, wake_at: nil, node_id: nil)
  end

  def authorized_node
    current = node
    JrcRelationship::PlaybookFlowContinuation.authorize_node!(@run, current) if current
    current
  end

  def branef? = JrcFlows::BranefUraLifecycle.profile?(@run.settings)

  def wait_for_branef_input(current)
    if current['type'] == 'branef_menu'
      trail = (@run.settings['_branef_menu_trail'] ||= [])
      unless trail.last&.fetch('node_id') == current['id']
        trail.shift if trail.size >= 100
        trail << { 'node_id' => current['id'], 'variables' => @run.variables.except('message').deep_dup }
      end
    end
    @run.settings['_branef_attempts'] = 0
    first_visit = JrcFlows::BranefUraLifecycle.first_input?(@run) && !@run.settings['_branef_greeted']
    prompt = branef_prompt(JrcFlows::BranefUraNodes.prompt(current, first_visit: first_visit))
    @run.settings['_branef_greeted'] = true if first_visit
    JrcFlows::BranefUraLifecycle.wait_for_menu(@run, prompt) if current['type'] == 'branef_menu'
    wait!(current['data'].fetch('timeout'), 'waiting')
  end

  def branef_prompt(text) = JrcFlows::Actions.new(@run).execute('message', { 'text' => text })

  def consume_branef_input(message)
    current = node
    data = current.fetch('data')
    reply = @run.variables.fetch('message')
    menu = current['type'] == 'branef_menu'
    if menu && %w[0 voltar].include?(reply.strip.downcase)
      trail = @run.settings.fetch('_branef_menu_trail')
      trail.pop if trail.size > 1
      target = trail.fetch(-1)
      @run.variables = target.fetch('variables').deep_dup.merge('message' => reply)
      @run.node_id = target.fetch('node_id')
      return
    end
    return advance!('timeout') if !menu && @run.wake_at && message.created_at > @run.wake_at

    value = if menu
              reply.strip if JrcFlows::BranefUraNodes.rows(data['options']).any? { |row| row['value'] == reply.strip }
            else
              JrcFlows::BranefUraNodes.capture(data.fetch('format'), reply)
            end
    if value
      @run.variables[data.fetch('variable')] = value
      return advance!(menu ? "option-#{value}" : 'next')
    end
    @run.settings['_branef_attempts'] += 1
    return advance!('exhausted') if @run.settings['_branef_attempts'] >= data.fetch('attempts')

    branef_prompt(JrcFlows::BranefUraNodes.prompt(current, retrying: true))
    @run.save!
    :waiting
  end

  def wait!(seconds, status)
    return @run.update!(status: status, wake_at: nil) if branef? && seconds.zero?

    @run.update!(status: status, wake_at: seconds.seconds.from_now)
    return if JrcRelationship::PlaybookFlowContinuation.managed?(@run)

    JrcRelationship::PlaybookFlowContinuation.resume_job(@run).set(wait_until: @run.wake_at).perform_later(@run.id, @run.wake_version)
  end
end

JrcFlows::Runner.prepend(JrcFlows::BranefUraTurns)
JrcFlows::Runner.prepend(JrcFlows::OwnershipEntrypoints::Runner)
