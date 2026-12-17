import {
  visibleSidebarSections,
  cockpitEntryVisible,
  isBranefAgent,
} from '../temporaryVisibility';

describe('Branef workspace menu', () => {
  const account = { branef_workspace: true };
  const allowed = [
    'JRC Cockpit',
    'Inbox',
    'JRC Service Desk',
    'JRC Broker Connections',
    'Video Conference',
  ];
  const entries = names => names.map(name => ({ name }));
  const admin = [
    'Reports',
    'Settings',
    'JRC AI Agents',
    'JRC Service Desk Structure',
    'Future module',
  ];
  const sections = [
    { items: entries(allowed) },
    {
      items: entries([
        'CRM',
        'Backoffice',
        'JRC Campaigns',
        'Campaigns',
        'JRC University',
      ]),
    },
    { items: entries(admin) },
  ];

  it('keeps only the five operational items for non-administrators', () => {
    expect(visibleSidebarSections(sections, account, true)).toEqual([
      sections[0],
    ]);
    expect(isBranefAgent(account, 'agent')).toBe(true);
    expect(isBranefAgent(account, undefined)).toBe(true);
    expect(isBranefAgent(account, 'administrator')).toBe(false);
    expect(isBranefAgent({}, 'agent')).toBe(false);
  });
  it('retains management tools and removes empty groups for administrators', () => {
    expect(visibleSidebarSections(sections, account, false)).toEqual([
      sections[0],
      sections[2],
    ]);
  });
  it('respects disabled items and per-account exclusions', () => {
    const restricted = {
      ...account,
      custom_attributes: { jrc_navigation: { hidden_entries: ['Inbox'] } },
    };
    expect(
      visibleSidebarSections(
        [
          {
            items: [
              { name: 'Inbox' },
              { name: 'JRC Service Desk', disabled: true },
            ],
          },
        ],
        restricted,
        true
      )
    ).toEqual([]);
  });
  it('keeps the cockpit shortcuts aligned even when the module has no route', () => {
    [false, true].forEach(agent => {
      [
        { key: 'crm' },
        { key: 'campaigns' },
        { route: 'crm_backoffice' },
        { route_name: 'crm_deals' },
      ].forEach(item => {
        expect(cockpitEntryVisible(item, account, agent)).toBe(false);
        expect(cockpitEntryVisible(item, {}, agent)).toBe(true);
      });
      [
        { route: 'home' },
        { key: 'service_desk', route: 'jrc_service_desk_glpi' },
        { key: 'video_conference', route: 'video_conference_index' },
        { key: 'broker', route: 'jrc_broker_connections' },
      ].forEach(item => {
        expect(cockpitEntryVisible(item, account, agent)).toBe(true);
      });
      [
        { key: 'reports' },
        { key: 'nico' },
        { route: 'settings_inbox_list' },
        { route: 'unknown' },
      ].forEach(item => {
        expect(cockpitEntryVisible(item, account, agent)).toBe(!agent);
      });
    });
    expect(
      cockpitEntryVisible({ key: 'broker', available: false }, account, true)
    ).toBe(false);
  });
});

describe('temporary sidebar presentation', () => {
  it('hides configured entries only for the selected account without mutating the menu', () => {
    const sections = [
      { items: [{ name: 'WhatsApp Calling' }, { name: 'Inbox' }] },
    ];
    const account = {
      custom_attributes: {
        jrc_navigation: { hidden_entries: ['WhatsApp Calling'] },
      },
    };
    expect(visibleSidebarSections(sections, account)[0].items).toEqual([
      { name: 'Inbox' },
    ]);
    expect(visibleSidebarSections(sections)[0].items).toHaveLength(2);
  });
  it('hides only the three legacy entries without changing other modules or routes', () => {
    const calls = {
      name: 'JRC Calls Center',
      label: 'Ligações',
      children: [
        { name: 'Webphone', label: 'Ramal JRC', to: { name: 'ramal_index' } },
        { name: 'Call History', label: 'Histórico de ligações' },
      ],
    };
    const retained = [
      calls,
      ...[
        'CRM',
        'JRC Campaigns',
        'JRC Service Desk',
        'JRC Projects',
        'JRC Agenda',
        'Contacts',
        'Settings',
      ].map(name => ({ name })),
    ];
    const legacy = ['Calls', 'Campaigns', 'Portals'].map(name => ({
      name,
      to: { name: `${name}-route` },
    }));
    const sections = [
      { name: 'main', items: [...retained, ...legacy] },
      { name: 'legacy-tools', items: legacy },
      { name: 'empty', items: [] },
    ];
    const before = JSON.stringify(sections);
    const result = visibleSidebarSections(sections);
    expect(result.map(section => section.name)).toEqual(['main']);
    expect(result[0].items).toEqual(retained);
    expect(result[0].items[0]).toBe(calls);
    expect(result[0].items[0].children[0].label).toBe('Ramal JRC');
    expect(JSON.stringify(sections)).toBe(before);
  });

  it.each(['administrator', 'agent'])(
    'applies equally to %s in any account without consulting permissions',
    role => {
      [1, 2, 999].forEach(accountId => {
        const items = ['Calls', 'Campaigns', 'Portals', 'JRC Calls Center'].map(
          name => ({ name, role, accountId })
        );
        expect(visibleSidebarSections([{ items }])[0].items).toEqual([
          items[3],
        ]);
      });
    }
  );
});
