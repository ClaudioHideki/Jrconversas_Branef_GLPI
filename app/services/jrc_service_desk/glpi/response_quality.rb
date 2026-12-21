# frozen_string_literal: true

module JrcServiceDesk::Glpi::ResponseQuality
  VERSION = 'branef_response_v1'
  DIALOGUE_VERSION = 'branef_dialogue_v1'
  WEIGHTS = { 'understanding' => 15, 'courtesy' => 10, 'clarity' => 10, 'writing' => 10, 'follow_through' => 15 }.freeze
  LEVELS = [0, 25, 50, 75, 100].freeze
  CLASSIFICATIONS = { 90 => 'excellent', 80 => 'good', 60 => 'regular', 40 => 'poor', 0 => 'terrible' }.freeze

  def self.evaluate(raw, messages, dialogue: false)
    raise JrcNico::RuntimeClient::Error, 'invalid_response' unless raw.is_a?(Hash) && raw.keys.sort == WEIGHTS.keys.sort

    eligible = messages.select do |row|
      next false unless row[:role] == 'operator'

      dialogue ? row[:id].is_a?(Integer) && row[:id].positive? : row[:id].to_s.match?(%r{\AITIL(?:Followup|Solution)/})
    end
    references = eligible.pluck(:id).to_set
    criteria = WEIGHTS.to_h do |key, weight|
      [key, criterion(raw.fetch(key), weight, references)]
    end
    maximum = WEIGHTS.values.sum
    complete = criteria.values.none? { |item| item[:points].nil? }
    points = criteria.values.sum { |item| item[:points] || 0 } if complete
    score = (points * 100 / maximum).round if complete
    classification = CLASSIFICATIONS.find { |minimum, _label| score >= minimum }.last if complete
    { version: dialogue ? DIALOGUE_VERSION : VERSION, criteria: criteria, maximum: maximum, points: points, score: score, classification: classification }
  end

  def self.criterion(item, weight, references)
    unless item.is_a?(Hash) && item.keys.sort == %w[message_id observation percent] &&
           item['observation'].is_a?(String) && item['observation'].strip.present? && item['observation'].length <= 500
      raise JrcNico::RuntimeClient::Error, 'invalid_response'
    end

    percent, reference = item.values_at('percent', 'message_id')
    valid = percent.nil? ? reference.nil? : percent.is_a?(Integer) && LEVELS.include?(percent) && references.include?(reference)
    raise JrcNico::RuntimeClient::Error, 'invalid_response' unless valid

    { maximum: weight, points: percent.nil? ? nil : weight * percent / 100.0,
      message_id: reference, observation: JrcServiceDesk::Glpi::SentimentEvidence.mask(item['observation'].strip) }
  end
  private_class_method :criterion
end
