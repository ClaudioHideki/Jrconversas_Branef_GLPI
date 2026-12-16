# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::CategoryChoices
  PRIORITIES = { 2 => 'Baixa', 3 => 'Média', 4 => 'Alta', 6 => 'Crítica' }.freeze

  def initialize(configuration)
    @configuration = configuration
  end

  def facets(route)
    system = @configuration.catalogue.fetch('systems').find { |row| row['code'] == route['system'] }
    reason = system.fetch('reasons').find { |row| row['code'] == route['reason'] }
    { 'system' => system.fetch('label'), 'location' => label(system.fetch('locations'), route['location']),
      'profile' => label(system.fetch('profiles'), route['profile']), 'reason' => reason.fetch('label'),
      'subject' => label(reason.fetch('subjects'), route['subject']), 'severity' => PRIORITIES.fetch(route['priority'], route['severity']) }
  end

  private

  def label(rows, code)
    rows.find { |row| row['code'] == code }&.fetch('label')
  end
end
