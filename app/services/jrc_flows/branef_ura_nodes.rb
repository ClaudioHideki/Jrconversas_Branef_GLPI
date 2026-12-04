# frozen_string_literal: true

class JrcFlows::BranefUraNodes
  TYPES = %w[branef_continue branef_menu branef_input branef_field branef_schedule].freeze
  WAITS = %w[branef_menu branef_input].freeze
  VARIABLE = /\A[a-zA-Z][a-zA-Z0-9_]{0,63}\z/
  CLOCK = /\A(?:[01]\d|2[0-3]):[0-5]\d\z/
  BACK_HINT = 'Digite 0 ou voltar para retornar ao menu anterior.'

  class << self
    def ports(node)
      case node['type']
      when 'branef_menu' then rows(node['data']['options']).filter_map { |row| "option-#{row['value']}" if row.is_a?(Hash) } + ['exhausted']
      when 'branef_input' then %w[next exhausted timeout]
      when 'branef_field' then %w[success error]
      when 'branef_schedule' then %w[open closed]
      else ['next']
      end
    end

    def valid?(node, first_menu)
      data = node['data']
      case node['type']
      when 'branef_continue' then true
      when 'branef_menu'
        options = rows(data['options'])
        first = node['id'] == first_menu
        valid_wait?(data) && (!data.key?('greeting') || (first && text?(data['greeting']))) &&
          data['timeout'] == (first ? 600 : 0) && options.size.between?(1, 100) &&
          options.all? { |row| row.is_a?(Hash) && row['value'].is_a?(String) && row['value'].match?(/\A[\w-]{1,64}\z/) && text?(row['label']) } &&
          options.pluck('value').uniq.size == options.size
      when 'branef_input'
        valid_wait?(data) && %w[text email cpf cnpj].include?(data['format']) &&
          data['timeout'].is_a?(Integer) && data['timeout'].between?(0, 604_800)
      when 'branef_field'
        %w[source target error_variable].all? { |key| variable?(data[key]) } && data['target'] != data['error_variable'] &&
          data['field'].is_a?(String) && data['field'].match?(/\A\w+(?:\.\w+){0,15}\z/)
      when 'branef_schedule'
        weekly = rows(data['weekly'])
        data['timezone'].is_a?(String) && ActiveSupport::TimeZone[data['timezone']] && weekly.size.between?(1, 100) &&
          weekly.all? do |row|
            row.is_a?(Hash) && (0..6).include?(row['day']) && %w[start end].all? { |key| row[key].is_a?(String) && CLOCK.match?(row[key]) } &&
              row['start'] < row['end']
          end
      end
    end

    def prompt(node, retrying: false, first_visit: false)
      data = node.fetch('data')
      return retrying ? data.fetch('error') : data.fetch('text') if node['type'] == 'branef_input'

      options = rows(data.fetch('options')).map { |row| "#{row.fetch('value')} - #{row.fetch('label')}" }
      menu = [(data['error'] if retrying), data.fetch('text'), *options, BACK_HINT].compact.join("\n")
      first_visit && data['greeting'].present? ? "#{data['greeting']}\n\n#{menu}" : menu
    end

    def capture(format, raw)
      value = raw.strip
      return if value.empty? || raw.length > 4096
      return raw if format == 'text'
      return value if format == 'email' && value.match?(/\A(?!\.)(?!.*\.\.)[A-Z0-9_'+.\-]*[A-Z0-9_+\-]@(?:[A-Z0-9][A-Z0-9\-]*\.)+[A-Z]{2,}\z/i)
      return unless %w[cpf cnpj].include?(format)

      cpf = format == 'cpf'
      pattern = cpf ? /\A(?:\d{11}|\d{3}\.\d{3}\.\d{3}-\d{2})\z/ : /\A(?:[A-Z0-9]{12}\d{2}|[A-Z0-9]{2}\.[A-Z0-9]{3}\.[A-Z0-9]{3}\/[A-Z0-9]{4}-\d{2})\z/
      return unless pattern.match?(value.upcase)

      digits = value.upcase.delete('./-')
      return if digits.chars.uniq.one?

      (digits.size - 2...digits.size).each do |length|
        sum = length.times.sum { |index| (digits.getbyte(index) - 48) * (cpf ? length + 1 - index : (length - 1 - index) % 8 + 2) }
        remainder = sum % 11
        return unless digits[length].to_i == (remainder < 2 ? 0 : 11 - remainder)
      end
      digits
    end

    def field(data, variables)
      return field_error(data, variables, 'AUTOMATION_DATA_REFERENCE_MISSING') unless variables.key?(data.fetch('source'))

      value = variables.fetch(data['source'])
      value = JSON.parse(value) if value.is_a?(String)
      data.fetch('field').split('.').each do |key|
        return field_error(data, variables, 'AUTOMATION_DATA_FIELD_MISSING') unless value.is_a?(Hash) && value.key?(key)

        value = value.fetch(key)
      end
      variables[data.fetch('target')] = value
      'success'
    rescue JSON::ParserError
      field_error(data, variables, 'AUTOMATION_DATA_FIELD_MISSING')
    end

    def open?(data, now = Time.current)
      local = now.in_time_zone(data.fetch('timezone'))
      time = local.strftime('%H:%M')
      rows(data.fetch('weekly')).any? { |row| row['day'] == local.wday && row['start'] <= time && time < row['end'] }
    end

    def rows(json)
      return [] unless json.is_a?(String)

      result = JSON.parse(json)
      result.is_a?(Array) ? result : []
    rescue JSON::ParserError
      []
    end

    private

    def variable?(value) = value.is_a?(String) && VARIABLE.match?(value)
    def text?(value) = value.is_a?(String) && value.present? && value.size <= 4096

    def valid_wait?(data)
      variable?(data['variable']) && text?(data['text']) && text?(data['error']) && data['attempts'].is_a?(Integer) && data['attempts'].between?(1, 100)
    end

    def field_error(data, variables, code)
      variables[data.fetch('error_variable')] = { 'code' => code }
      'error'
    end
  end
end
