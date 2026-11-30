# frozen_string_literal: true

class JrcServiceDesk::Glpi::SentimentBatch
  Batch = JrcServiceDesk::GlpiSentimentBatch
  LEASE = 10.minutes

  def prepare(access:, values:)
    authorize!(access)
    filters = values
    started_at = Time.current
    window = filters.slice('from', 'to')
    query = filters.except('from', 'to')
    data = if window.empty?
             JrcServiceDesk::Glpi::Overview.new.selection(access: access, filters: query)
           else
             JrcServiceDesk::Glpi::HistoricalSentiment.new(access: access, observed_until: started_at, **window.symbolize_keys)
                                                       .candidate_selection(filters: query)
           end
    if data.coverage.fetch(:state) != 'complete'
      raise JrcServiceDesk::Glpi::Error.new('sentiment_coverage_incomplete', 422)
    end
    tickets = data.scope.distinct.order(:remote_id).pluck(:remote_id, :entity_id)
    raise ArgumentError if tickets.empty?

    batch = Batch.transaction do
      record = Batch.create!(account: access.context.account, account_user: access.context.account_user, glpi_connection: access.connection,
                             connection_version: access.connection.lock_version, entity_ids: tickets.map(&:last).uniq,
                             filters: filters, coverage: data.coverage, total: tickets.size, created_at: started_at)
      tickets.each_slice(1000) do |rows|
        record.items.insert_all!(rows.map { |remote_id, entity_id| { remote_id: remote_id, entity_id: entity_id } })
      end
      record
    end
    JrcServiceDesk::GlpiSentimentBatchJob.perform_later(batch.id)
    batch
  rescue ActiveRecord::RecordNotUnique
    raise JrcServiceDesk::Glpi::Error.new('sentiment_batch_active', 409)
  end

  def latest(access:)
    authorize!(access)
    batch = owned(access).where(connection_version: access.connection.lock_version).order(id: :desc).first
    authorize!(access, batch) if batch
    batch
  end

  def find(access:, id:)
    authorize!(access)
    batch = owned(access).find(JrcServiceDesk::Input.id(id))
    authorize!(access, batch)
    batch
  end

  def cancel(batch:)
    batch.with_lock do
      if %w[queued running].include?(batch.state)
        batch.items.where(state: 'queued').update_all(state: 'cancelled', updated_at: Time.current)
        batch.update!(state: batch.items.exists?(state: 'running') ? 'cancelling' : 'cancelled')
      end
    end
    batch
  end

  # The consolidated view uses the current authorized projection and excludes
  # free text. Full analysis is disclosed only after a live GLPI read.
  def rows(batch:, access:, page:)
    authorize!(access, batch)
    page = JrcServiceDesk::Input.id(page)
    raise ArgumentError unless page <= 100_000

    snapshots = JrcServiceDesk::GlpiTicketSnapshot.current_for(access.connection)
                   .where(entity_id: access.entity_ids, unit_id: access.context.unit_scope.select(:id))
    scope = batch.items.where(
      snapshots.where('remote_id = jrc_service_desk_glpi_sentiment_items.remote_id AND entity_id = jrc_service_desk_glpi_sentiment_items.entity_id')
               .arel.exists
    )
    items = scope.order(:remote_id).offset((page - 1) * 100).limit(100).to_a
    fields = JrcServiceDesk::Glpi::HistoricalSentiment::TICKET_FIELDS + %w[title technician group]
    columns = fields.map { |key| "'#{key}', payload->'#{key}'" }
    select_metadata = Arel.sql("jsonb_strip_nulls(jsonb_build_object(#{columns.join(', ')}))")
    metadata = snapshots.where(remote_id: items.map(&:remote_id)).pluck(:remote_id, :entity_id, select_metadata)
                        .to_h { |remote_id, entity, payload| [[remote_id, entity], payload] }
    visible = items.select { |item| metadata.key?([item.remote_id, item.entity_id]) }
    ids = visible.flat_map do |item|
      operators = Array(item.result&.fetch('author_records', nil)).select { |row| row['role'] == 'operator' }
      operators.pluck('author_id') + Array(item.result&.dig('assignment', 'technician_ids'))
    end
    names = JrcServiceDesk::Glpi::HistoricalSentiment.operator_names(access, ids)
    { items: visible.map { |item| summary(item, metadata.fetch([item.remote_id, item.entity_id]), names) }, page: page, total: scope.count, per_page: 100 }
  end

  def detail(batch:, access:, id:)
    authorize!(access, batch)
    item = batch.items.find_by!(remote_id: JrcServiceDesk::Input.id(id), state: %w[analyzed no_public_text])
    JrcServiceDesk::Glpi::Client.new(access.connection).session(read_only: true) do |client|
      result = analysis_for(batch, access).detail(client: client, ticket_id: item.remote_id, expected_entity: item.entity_id, stored: item.result)
      worker_access(batch)
      result
    end
  end

  def step(batch)
    item = claim(batch)
    return unless item

    access = worker_access(batch)
    analysis = analysis_for(batch, access)
    result = JrcServiceDesk::Glpi::Client.new(access.connection).session(read_only: true) do |client|
      analysis.analyze(client: client, ticket_id: item.remote_id, expected_entity: item.entity_id, display_names: false) do
        unless item.reload.state == 'running' && LEASE.ago < item.updated_at
          raise JrcServiceDesk::Glpi::Error.new('interrupted', 409)
        end
      end
    end
    worker_access(batch)
    persisted = result.except(:conversation, :ticket_metadata)
    persisted[:ticket_metadata] = result[:ticket_metadata].except('title', 'technician', 'group') if result[:ticket_metadata]
    finish_item(item, state: result.fetch(:status), result: persisted)
  rescue JrcNico::RunCapacity::Exceeded => error
    if error.code == 'concurrency_limit'
      finish_item(item, state: 'queued')
      return 30.seconds
    end

    stop_with_error(batch, item, error.code)
  rescue JrcServiceDesk::Glpi::Error, JrcNico::RuntimeClient::Error => error
    if %w[not_configured configuration_changed provider_authentication_failed provider_unauthorized provider_forbidden].include?(error.code)
      stop_with_error(batch, item, error.code)
    else
      finish_item(item, state: 'failed', error: error.code)
      return 1.minute if error.code == 'provider_rate_limited'
    end
  rescue Pundit::NotAuthorizedError
    # Losing the ticket is different from losing the right to run the batch.
    finish_item(item, state: 'failed', error: 'access_revoked')
    begin
      worker_access(batch)
    rescue Pundit::NotAuthorizedError, JrcServiceDesk::Glpi::Error
      stop_with_error(batch, item, 'access_revoked')
    end
  rescue StandardError => error
    raise unless item

    finish_item(item, state: 'failed', error: 'unavailable')
    Rails.logger.warn("GLPI sentiment batch #{batch.id} item #{item.id}: #{error.class.name}")
  end

  private

  def analysis_for(batch, access)
    window = batch.filters.slice('from', 'to').symbolize_keys
    window = { scope: 'ticket' } if window.empty?
    JrcServiceDesk::Glpi::HistoricalSentiment.new(access: access, observed_until: batch.created_at, **window)
  end

  def owned(access)
    Batch.where(account_id: access.context.account.id, account_user_id: access.context.account_user.id, glpi_connection: access.connection)
  end

  def authorize!(access, batch = nil)
    access.ready!
    policy = JrcServiceDesk::GlpiPolicy.new(access.context.to_h, :glpi)
    raise Pundit::NotAuthorizedError unless policy.report? && access.all_tickets?
    return access unless batch

    raise Pundit::NotAuthorizedError unless batch.account_id == access.context.account.id && batch.account_user_id == access.context.account_user.id
    raise Pundit::NotAuthorizedError unless (batch.entity_ids - access.entity_ids).empty?
    unless access.connection.id == batch.glpi_connection_id && access.connection.lock_version == batch.connection_version
      raise JrcServiceDesk::Glpi::Error.new('configuration_changed', 409)
    end

    access
  end

  def worker_access(batch)
    member = AccountUser.find_by(id: batch.account_user_id, account_id: batch.account_id)
    raise Pundit::NotAuthorizedError unless member

    authorize!(JrcServiceDesk::Glpi::Access.new(account: batch.account, user: member.user, account_user: member), batch)
  end

  def claim(batch)
    batch.with_lock do
      return unless Batch::ACTIVE_STATES.include?(batch.state)

      batch.items.where(state: 'running', updated_at: ...LEASE.ago)
           .update_all(state: 'failed', error: 'interrupted', updated_at: Time.current)
      return if batch.items.exists?(state: 'running')

      if batch.state == 'cancelling'
        batch.update!(state: 'cancelled')
        return
      end
      item = batch.items.where(state: 'queued').order(:id).first
      if item
        item.update!(state: 'running')
        batch.update!(state: 'running')
      else
        batch.update!(state: 'complete')
      end
      item
    end
  end

  def finish_item(item, **attributes)
    item.batch.with_lock do
      next unless item.reload.state == 'running'

      attributes = { state: 'cancelled' } if item.batch.state == 'cancelling' && attributes[:state] == 'queued'
      item.update!(attributes)
      item.batch.update!(state: 'cancelled') if item.batch.state == 'cancelling'
    end
  end

  def stop_with_error(batch, item, code)
    finish_item(item, state: 'failed', error: code)
    batch.with_lock do
      next unless Batch::ACTIVE_STATES.include?(batch.state)

      batch.items.where(state: 'queued').update_all(state: 'cancelled', updated_at: Time.current)
      batch.update!(state: 'failed', error: code)
    end
  end

  def summary(item, projected, names)
    result = (item.result || {}).slice('period', 'model', 'usage', 'analyzed_at', 'assignment')
    metadata = (item.result&.fetch('ticket_metadata', {}) || {}).slice(*JrcServiceDesk::Glpi::HistoricalSentiment::TICKET_FIELDS)
    if item.result&.fetch('source_version', nil).present? && item.result['source_version'] == projected['date_mod']
      metadata = projected.except('technician', 'group').merge(metadata)
      technician_ids = result.dig('assignment', 'technician_ids')
      if technician_ids.present?
        metadata['technician'] = JrcServiceDesk::Glpi::HistoricalSentiment.source_label(projected['technician']) ||
                                 JrcServiceDesk::Glpi::HistoricalSentiment.assigned_label(technician_ids, names)
      end
      metadata['group'] = JrcServiceDesk::Glpi::HistoricalSentiment.source_label(projected['group']) if result.dig('assignment', 'group_ids').present?
    end
    result['ticket_metadata'] = metadata
    if item.result&.key?('report')
      rubric = item.result['quality_rubric']
      if rubric
        result['quality_rubric'] = rubric.slice('score', 'points', 'maximum', 'classification').merge(
          'criteria' => rubric.fetch('criteria').transform_values { |criterion| criterion.except('observation') }
        )
      end
      if item.result['author_records'].is_a?(Array)
        operators = item.result['author_records'].filter_map do |record|
          record.slice('id', 'role', 'author_id', 'occurred_at', 'courtesy_signal', 'writing_review') if record['role'] == 'operator'
        end
        result['author_records'] = JrcServiceDesk::Glpi::HistoricalSentiment.with_author_names(operators, names)
      end
      risks = item.result.fetch('report')['risks']
      result['supervision_alert'] = risks.any? if risks.is_a?(Array) && risks.all? { |risk| risk.is_a?(String) && risk.present? }
      result['report'] = item.result.fetch('report').slice('customer_sentiment', 'agent_sentiment', 'quality_score')
      result['source_window'] = item.result.fetch('source_window').slice('analyzed_records', 'omitted_records', 'truncated_records')
    end
    result.merge(ticket_id: item.remote_id, title: projected['title'], status: item.state, error: item.error)
  end
end
