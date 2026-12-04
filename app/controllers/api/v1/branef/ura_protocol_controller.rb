# frozen_string_literal: true

class Api::V1::Branef::UraProtocolController < ActionController::API
  before_action :authenticate_reader

  def challenge
    render plain: JrcServiceDesk::Intake::EntryProtocol.issue
  end

  def lookup
    protocol = JrcServiceDesk::Intake::EntryProtocol.lookup(params[:challenge])
    return head :not_found unless protocol

    render plain: protocol
  end

  private

  def authenticate_reader
    response.set_header('Cache-Control', 'no-store')
    bearer = request.authorization.to_s[/\ABearer ([^\s]{1,512})\z/, 1]
    head :unauthorized unless JrcServiceDesk::Intake::EntryProtocol.authenticated?(bearer)
  end
end
