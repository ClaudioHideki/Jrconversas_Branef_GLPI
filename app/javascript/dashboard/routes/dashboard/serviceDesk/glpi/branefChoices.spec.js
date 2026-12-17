import { describe, expect, it } from 'vitest';
import { operationalChoices } from './branefChoices';
import { visibleSidebarSections } from 'dashboard/components-next/sidebar/temporaryVisibility';

const data = {
  branef_workspace: true,
  entities: [
    { id: 1, name: 'SUPORTE > PGCP' },
    { id: 4, name: 'SUPORTE > PGLS' },
    { id: 14, name: 'SUPORTE > pgls > SALVADOR' },
    { id: 5, name: 'PGSL' },
    { id: 9, name: 'SISVISA' },
    { id: 10, name: 'SIVISA+' },
  ],
  categories: [
    { entity_id: '14', name: 'Acesso' },
    { entity_id: 1, name: 'PGSL · BUG' },
    { entity_id: 9, name: 'Acesso' },
  ],
};
describe('Branef operational choices', () => {
  it('excludes the retired system and its children without hiding historical records', () => {
    const choices = operationalChoices(data);
    expect(choices.entities.map(row => row.id)).toEqual([1, 9, 10]);
    expect(choices.categories).toEqual([data.categories[2]]);
    expect(data.entities).toHaveLength(6);
    const history = { branef_workspace: true, items: [{ name: 'PGLS' }] };
    expect(operationalChoices(history)).toEqual(history);
  });
  it('preserves other accounts', () => {
    const other = { ...data, branef_workspace: false };
    expect(operationalChoices(other)).toBe(other);
  });
  it('keeps enabled navigation for agents and does not change administrator controls', () => {
    const sections = [
      { items: [{ name: 'Inbox' }, { name: 'Reports', disabled: true }] },
    ];
    const account = { branef_workspace: true };
    expect(visibleSidebarSections(sections, account, true)[0].items).toEqual([
      { name: 'Inbox' },
    ]);
    expect(visibleSidebarSections(sections, account, false)).toEqual(sections);
    expect(visibleSidebarSections(sections, {}, true)).toEqual(sections);
  });
});
