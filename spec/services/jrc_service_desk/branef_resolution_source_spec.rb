require 'rails_helper'

RSpec.describe JrcServiceDesk::BranefResolution::Source do
  let(:source) { described_class.allocate }
  let(:contact) { instance_double(Contact, email: nil) }
  let(:conversation) { instance_double(Conversation, contact: contact, contact_id: 11) }
  let(:access) { instance_double(JrcServiceDesk::Glpi::Access, glpi_user_id: technician_id) }
  let(:technician_id) { 37 }
  let(:route) { { 'entity_id' => 9, 'category_id' => 70, 'system' => 'sisvisa', 'location' => 'bahia', 'subject' => 'functionalities', 'reason' => 'bug' } }
  let(:configuration) { instance_double(JrcServiceDesk::IntakeConfiguration, catalogue: {}) }
  let(:catalogue) { instance_double(JrcServiceDesk::Intake::Catalogue, classify: {}) }
  let(:mapping) { instance_double(JrcServiceDesk::Intake::Mapping, creation_values: { 'entities_id' => 9, '_groups_id_assign' => 3 }) }

  before do
    source.instance_variable_set(:@conversation, conversation)
    source.instance_variable_set(:@access, access)
    source.instance_variable_set(:@selection, { 'configuration_id' => 5, 'subject' => 'Synthetic test' })
    allow(source).to receive(:route).and_return(route)
    allow(source).to receive(:title).with('Synthetic test').and_return('[JRC-1-101] Synthetic test')
    allow(source).to receive(:requester_attributes).with(mapping, nil).and_return('_users_id_requester' => 0)
    allow(JrcServiceDesk::IntakeConfiguration).to receive(:find).with(5).and_return(configuration)
    allow(JrcServiceDesk::Intake::Catalogue).to receive(:new).with({}).and_return(catalogue)
    allow(JrcServiceDesk::Intake::Mapping).to receive(:new).and_return(mapping)
  end

  it 'assigns the mapped human technician and preserves the selected group, category and planned status' do
    expect(source.send(:creation_attributes)).to include('_users_id_assign' => 37, '_groups_id_assign' => 3,
      'itilcategories_id' => 70, 'status' => 3, 'name' => '[JRC-1-101] Synthetic test')
  end

  context 'without a documented GLPI identity' do
    let(:technician_id) { nil }

    it 'does not invent a technician or use the API technical user as the agent' do
      expect(source.send(:creation_attributes)).not_to have_key('_users_id_assign')
    end
  end
end
