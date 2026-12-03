# frozen_string_literal: true

class JrcServiceDesk::GlpiPolicy < JrcServiceDesk::OperationalPolicy
  def read?
    operational_context.native_operator? && (operational_context.capability?(:tickets_view) || queue_read_only?)
  end

  def manage?
    read? && operational_context.administrator? && operational_context.capability?(:settings_view)
  end

  def create?
    read? && !queue_read_only? && operational_context.capability?(:tickets_create)
  end

  def trash?
    read? && operational_context.administrator?
  end

  # Per-operation capabilities and live account/unit access are checked by Execute.
  def operate?
    read? && !queue_read_only?
  end

  def report?
    read? && !queue_read_only? && operational_context.capability?(:dashboard_view)
  end

  def export?
    report? && operational_context.capability?(:tickets_view_all)
  end

  def queue_read_only?
    operational_context.capability?(:glpi_queue_read)
  end
end
