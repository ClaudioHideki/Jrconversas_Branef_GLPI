# frozen_string_literal: true

class Api::V1::Accounts::Conversations::BranefProtocolsController < Api::V1::Accounts::Conversations::BaseController
  before_action :require_branef_operator

  def show
    first = params[:protocol].to_s.delete_prefix("JRC-#{@conversation.display_id}-")
    cycle = @conversation.branef_attendances.find_by!(first_message_id: JrcServiceDesk::Input.id(first))
    return head :not_found unless cycle.protocol == params[:protocol]

    render json: JrcServiceDesk::BranefProtocolHistory.new(cycle).call(params[:after])
  rescue ArgumentError, ActiveRecord::RecordNotFound
    head :not_found
  end

  def links
    page = JrcServiceDesk::Glpi::LinkedReferences.new.call(
      user_context: pundit_user, conversation_id: @conversation.id, after_link_id: JrcServiceDesk::Input.id(params[:after])
    )
    ids = page.fetch(:items).filter_map do |item|
      ref = item.fetch(:reference)
      ref['remote_id'] if ref['itemtype'] == 'Ticket'
    end
    rows = @conversation.branef_attendances.where(remote_id: ids).pluck(:first_message_id, :remote_id)
    cursor = page.fetch(:items).last.fetch(:link_id) if page.dig(:meta, :next_page)
    errors = page.dig(:coverage, :errors).except('not_authorized')
    render json: { tickets: rows.to_h { |first, id| ["JRC-#{@conversation.display_id}-#{first}", id] },
                   next_link_id: cursor, incomplete: errors.any? }
  rescue ArgumentError
    head :bad_request
  end

  private

  def require_branef_operator
    raise Pundit::NotAuthorizedError unless Current.user.is_a?(User) && Current.account_user

    head :not_found unless JrcServiceDesk::BranefAttendance.enabled?(@conversation)
  end
end
