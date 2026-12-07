class Public::Api::V1::CsatSurveyController < PublicController
  before_action :set_conversation
  before_action :set_message

  def show; end

  def update
    render json: { error: 'You cannot update the CSAT survey after 14 days' }, status: :unprocessable_entity and return if check_csat_locked

    @message.update!(message_update_params[:message])
  end

  private

  def set_conversation
    return if params[:id].blank?

    uuid, @attendance_survey_message_id = params[:id].to_s.split('--', 2)
    @conversation = Conversation.find_by!(uuid: uuid)
  end

  def set_message
    surveys = @conversation.messages.where(content_type: 'input_csat')
    if @attendance_survey_message_id.present?
      unless JrcServiceDesk::BranefAttendance.enabled?(@conversation) && @attendance_survey_message_id.match?(/\A[1-9][0-9]*\z/)
        raise ActiveRecord::RecordNotFound
      end
      @message = surveys.find(@attendance_survey_message_id)
      raise ActiveRecord::RecordNotFound if @message.content_attributes['branef_protocol'].blank?
    else
      @message = surveys.first!
    end
  end

  def message_update_params
    params.permit(message: [{ submitted_values: [:name, :title, :value, { csat_survey_response: [:feedback_message, :rating] }] }])
  end

  def check_csat_locked
    (Time.zone.now.to_date - @message.created_at.to_date).to_i > 14
  end
end
