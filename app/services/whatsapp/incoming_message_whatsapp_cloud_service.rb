# https://docs.360dialog.com/whatsapp-api/whatsapp-api/media
# https://developers.facebook.com/docs/whatsapp/api/media/

class Whatsapp::IncomingMessageWhatsappCloudService < Whatsapp::IncomingMessageBaseService
  attr_writer :verified_cloud_channel_id

  private

  def create_message(message, **options)
    super
    return unless @verified_cloud_channel_id && !outgoing_echo
    return unless incoming_message_source_ids(processed_params[:contacts].first).include?(@message.conversation.contact_inbox.source_id)

    @message.branef_provider_time = JrcServiceDesk::Intake::NativeEntryProtocol.provider_time(
      params, inbox.channel, @verified_cloud_channel_id, @message.source_id
    )
    @message.branef_route_digest = JrcServiceDesk::BranefNativeInput.route_digest(@message.conversation)
  end

  def processed_params
    @processed_params ||= params[:entry].try(:first).try(:[], 'changes').try(:first).try(:[], 'value')
  end

  def download_attachment_file(attachment_payload)
    url_response = HTTParty.get(
      inbox.channel.media_url(attachment_payload[:id]),
      headers: inbox.channel.api_headers
    )

    # This url response will be failure if the access token has expired.
    inbox.channel.authorization_error! if url_response.unauthorized?

    return unless url_response.success?

    downloaded_file = Down.download(url_response.parsed_response['url'], headers: inbox.channel.api_headers)
    # WhatsApp Cloud sends the original filename in the payload; preserve it so accented
    # names keep their correct extension instead of relying on the mangled remote metadata.
    filename = attachment_payload[:filename]
    downloaded_file.define_singleton_method(:original_filename) { filename } if filename.present?
    downloaded_file
  end
end
