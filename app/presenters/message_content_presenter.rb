class MessageContentPresenter < SimpleDelegator
  def outgoing_content
    Messages::MarkdownRendererService.new(
      content_with_survey_link,
      conversation.inbox.channel_type,
      conversation.inbox.channel
    ).render
  end

  def webhook_content
    Messages::WebhookContentNormalizer.normalize(content_with_survey_link)
  end

  private

  def content_with_survey_link
    return CsatSurveys::ChatReply.prompt(self) if CsatSurveys::ChatReply.invitation?(self)

    if should_append_survey_link?
      survey_link = survey_url(conversation.uuid)
      custom_message = inbox.csat_config&.dig('message')
      custom_message.present? ? "#{custom_message} #{survey_link}" : I18n.t('conversations.survey.response', link: survey_link)
    else
      content
    end
  end

  def should_append_survey_link?
    input_csat? && !inbox.web_widget?
  end

  def survey_url(conversation_uuid)
    reference = if JrcServiceDesk::BranefAttendance.enabled?(conversation) && content_attributes['branef_protocol'].present?
                  "#{conversation_uuid}--#{id}"
                else
                  conversation_uuid
                end
    "#{ENV.fetch('FRONTEND_URL', nil)}/survey/responses/#{reference}"
  end
end
