# frozen_string_literal: true

class InactivityMandatoryCategorySource < IntakeGlpiSource
  def initialize
    super
    rows['Entity/0']['tickettemplates_id'] = 9
    rows['TicketTemplate/9'] = { 'id' => 9, 'name' => 'Synthetic mandatory category', 'entities_id' => 0, 'is_recursive' => 1 }
  end

  def collection(path, *)
    return [{ 'id' => 1, 'tickettemplates_id' => 9, 'num' => 7 }] if path == 'TicketTemplate/9/TicketTemplateMandatoryField/'

    super
  end
end
