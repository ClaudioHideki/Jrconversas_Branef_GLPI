# frozen_string_literal: true

require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext/object/blank'

module JrcServiceDesk; end
module JrcServiceDesk::Intake; end
require_relative '../../app/services/jrc_service_desk/intake/catalogue'
require_relative '../../app/services/jrc_service_desk/intake/classification'
require_relative '../../app/services/jrc_service_desk/intake/input'

class IntakeSelectionWithoutIdentifierTest < Minitest::Test
  def test_uses_the_same_catalogue_for_a_selected_route_with_or_without_identity
    document = JSON.parse(File.read(File.join(__dir__, 'fixtures/intake_catalogue.json')))
    parser = JrcServiceDesk::Intake::Input.new(JrcServiceDesk::Intake::Catalogue.new(document))
    codes = { 'system' => 'example', 'location' => 'south', 'profile' => 'requester', 'reason' => 'question', 'subject' => 'access' }
    assert_equal 'Access', parser.selection(codes).fetch('subject_label')
    assert_raises(ArgumentError) { parser.call(codes) }
  end
end
