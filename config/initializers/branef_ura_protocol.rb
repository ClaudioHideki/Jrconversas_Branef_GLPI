# The HTTP query carries a short-lived correlation value. Keep it out of Rails request logs.
Rails.application.config.filter_parameters += [:challenge]
Rails.application.config.filter_parameters << lambda do |key, value|
  value.replace('[FILTERED]') if key.to_s == 'value_json' && value.is_a?(String) && value.start_with?('"branef-protocol-v1.')
end
