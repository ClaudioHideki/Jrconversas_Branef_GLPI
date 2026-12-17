# frozen_string_literal: true

# One rating belongs to the last closed attendance. This does not admit a new
# support cycle, infer a technician, or accept historical/observed messages.
class CsatSurveys::ChatReply
  def self.selected?(conversation)
    scope = ENV.fetch('BRANEF_CSAT_CHAT_SCOPE', '').split('/', -1)
    return false unless [2, 3].include?(scope.size) && scope.all? { |part| /\A[1-9]\d*\z/.match?(part) }

    JrcServiceDesk::BranefAttendance.enabled?(conversation) &&
      scope.take(2) == [conversation.account_id.to_s, conversation.inbox_id.to_s] &&
      (scope.size == 2 || scope.last == conversation.contact_id.to_s)
  end

  def self.invitation_attributes(conversation)
    return {} unless selected?(conversation)

    { 'branef_csat_chat' => true, 'branef_csat_expires_at' => 24.hours.from_now.iso8601(6) }
  end

  def self.invitation?(message)
    message.input_csat? && message.content_attributes['branef_csat_chat'] == true
  end

  def self.captured?(message)
    message.content_attributes['branef_csat_reply_to'].to_s.match?(/\A[1-9]\d*\z/)
  end

  def self.prompt(message)
    "#{message.content}\n1 - Ruim\n2 - Insatisfatório\n3 - Regular\n4 - Bom\n5 - Excelente\nResponda apenas com um número de 1 a 5."
  end

  def self.assigned_agent(message)
    return unless invitation?(message)

    attendance = message.conversation.branef_attendances.find_by(id: message.content_attributes['branef_attendance_id'])
    attendance&.account_user&.user if attendance&.protocol == message.content_attributes['branef_protocol']
  end

  def initialize(message)
    @message = message
    @conversation = message.conversation
  end

  def capture!
    return if self.class.captured?(@message) || !eligible_message?

    @conversation.with_lock('FOR NO KEY UPDATE') do
      next unless @conversation.resolved? && !@conversation.branef_attendances.open.exists?

      invitation = current_invitation
      next unless invitation && invitation.csat_survey_response.nil?

      answer = { 'csat_survey_response' => { 'rating' => @message.content.strip.to_i } }
      invitation.update!(content_attributes: invitation.content_attributes.merge('submitted_values' => answer))
      CsatSurveys::ResponseBuilder.new(message: invitation).perform
      @message.content_attributes = @message.content_attributes.merge('branef_csat_reply_to' => invitation.id)
    end
  end

  private

  def eligible_message?
    self.class.selected?(@conversation) && @message.incoming? && !@message.private? && @message.text? &&
      @message.sender == @conversation.contact && /\A[1-5]\z/.match?(@message.content.to_s.strip) &&
      @message.content_attributes.values_at('jrc_broker_historical', 'jrc_broker_message_origin').none?
  end

  def current_invitation
    attendance = @conversation.branef_attendances.where.not(closed_at: nil).order(id: :desc).first
    return unless attendance

    invitation = @conversation.messages.where(content_type: :input_csat).reorder(id: :desc).lock.first
    return unless matches_attendance?(invitation, attendance)

    expires = Time.iso8601(invitation.content_attributes.fetch('branef_csat_expires_at'))
    invitation if Time.current <= expires
  rescue ArgumentError, KeyError
    nil
  end

  def matches_attendance?(invitation, attendance)
    invitation && self.class.invitation?(invitation) && invitation.content_attributes['branef_protocol'] == attendance.protocol &&
      invitation.content_attributes['branef_attendance_id'].to_s == attendance.id.to_s
  end
end
