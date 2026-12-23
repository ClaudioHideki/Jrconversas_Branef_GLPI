# frozen_string_literal: true

# Explicit one-protocol review for guidance already written by the old listener.
# Never runs on inbound messages. Does not clear an assignment, reopen a chat,
# send a message or change a survey. Normal reentry still demands exact equality.
class JrcServiceDesk::Intake::CsatControlReview
  Reentry = JrcServiceDesk::Intake::ResolvedMenuReentry

  def initialize(conversation, protocol:, reply_id:, revision:)
    @conversation = conversation
    @protocol = protocol
    @reply_id = reply_id
    @revision = revision
  end

  def call!
    @conversation.with_lock('FOR NO KEY UPDATE') do
      @cycle = @conversation.branef_attendances.order(id: :desc).lock.first
      raise ArgumentError, 'csat_cycle_changed' unless confirmed_cycle?

      @reply = @conversation.messages.reorder(id: :desc).lock.first
      raise ArgumentError, 'csat_reply_changed' unless captured_reply? && matching_survey?
      raise ArgumentError, 'csat_control_changed' unless exact_revision? && matching_guidance?

      record_review!
    end
  end

  private

  def confirmed_cycle?
    @cycle && @cycle.protocol == @protocol && @cycle.closed_at && @cycle.state == 'confirmed' && @cycle.remote_id &&
      !@cycle.resolution.key?('csat_control_review') && resolved_menu?
  end

  def resolved_menu?
    @conversation.resolved? && !@conversation.assignee_agent_bot_id &&
      !@conversation.branef_attendances.open.exists? && JrcServiceDesk::Intake::UraMenuClock.configuration_id(@conversation) &&
      JrcServiceDesk::Intake::UraInactivity.selected_contact?(@conversation)
  end

  def captured_reply?
    @reply && @reply.id == @reply_id && @reply.incoming? && !@reply.private? && @reply.text? && current_customer_reply?
  end

  def current_customer_reply?
    @reply.created_at >= @cycle.closed_at && @reply.sender == @conversation.contact &&
      @reply.content_attributes.values_at('jrc_broker_historical', 'jrc_broker_message_origin').none? &&
      CsatSurveys::ChatReply.captured?(@reply)
  end

  def matching_survey?
    id = @reply.content_attributes.fetch('branef_csat_reply_to')
    prompt = @conversation.messages.where(content_type: :input_csat).reorder(id: :desc).lock.first
    return false unless prompt && prompt.id.to_s == id.to_s && CsatSurveys::ChatReply.invitation?(prompt)
    return false unless prompt.content_attributes['branef_protocol'] == @protocol
    return false unless prompt.content_attributes['branef_attendance_id'].to_s == @cycle.id.to_s

    same_respondent?(prompt.csat_survey_response)
  end

  def same_respondent?(survey)
    return false unless survey && survey.account_id == @conversation.account_id && survey.conversation_id == @conversation.id

    survey.contact_id == @conversation.contact_id && survey.rating.to_s == @reply.content.to_s.strip && same_operator?(survey)
  end

  def same_operator?(survey)
    survey.assigned_agent_id.present? && survey.assigned_agent_id == @cycle.account_user&.user_id
  end

  def exact_revision?
    @control = @cycle.resolution['closed_control']
    return false unless @control && @revision.is_a?(Integer) && @conversation.jrc_effect_control_revision == @revision

    @control == @conversation.slice(*Reentry::CONTROL_FIELDS).merge('jrc_effect_control_revision' => @revision - 1)
  end

  def matching_guidance?
    guidance = @conversation.custom_attributes['nico_assistance']
    return false unless guidance.is_a?(Hash) && guidance['detected_at'].is_a?(String)

    detected = Time.iso8601(guidance['detected_at'])
    guidance.except('detected_at') == JrcNico::IntentClassifier.call(@reply).except('detected_at') &&
      detected.between?(@reply.created_at.change(usec: 0), @reply.created_at + 30.seconds) &&
      @conversation.updated_at.between?(detected, detected + 2.seconds)
  end

  def record_review!
    review = { 'reply_id' => @reply.id, 'previous' => @control, 'revision' => @revision, 'reviewed_at' => Time.current.iso8601(6) }
    Reentry.capture(@conversation, @cycle)
    raise ArgumentError, 'csat_scope_changed' unless Reentry.available?(@conversation, @cycle)

    @cycle.update!(resolution: @cycle.resolution.merge('csat_control_review' => review))
  end
end
