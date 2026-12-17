// Presentation-only pause for legacy entries; routes, flags and access stay intact.
// Remove a name from this set to restore its navigation entry.
const hiddenEntries = new Set(['Calls', 'Campaigns', 'Portals']);
const retiredBranefEntries = new Set([
  'CRM',
  'Backoffice',
  'JRC Campaigns',
  'JRC University',
]);
const branefAgentEntries = new Set([
  'JRC Cockpit',
  'Inbox',
  'JRC Service Desk',
  'JRC Broker Connections',
  'Video Conference',
]);

// Report permissions alone do not make an agent an account administrator.
export const isBranefAgent = (account, role) =>
  account?.branef_workspace === true && role !== 'administrator';

export const navigationEntryVisible = (name, account) =>
  !hiddenEntries.has(name) &&
  !(account?.branef_workspace && retiredBranefEntries.has(name)) &&
  !(account?.custom_attributes?.jrc_navigation?.hidden_entries || []).includes(
    name
  );

export const visibleSidebarSections = (sections, account, agent = false) =>
  sections
    .map(section => ({
      ...section,
      items: section.items.filter(
        item =>
          navigationEntryVisible(item.name, account) &&
          (!agent ||
            !account?.branef_workspace ||
            (!item.disabled && branefAgentEntries.has(item.name)))
      ),
    }))
    .filter(section => section.items.length > 0);

const cockpitModules = new Map([
  ['service_desk', 'JRC Service Desk'],
  ['video_conference', 'Video Conference'],
  ['broker', 'JRC Broker Connections'],
]);
const cockpitRoutes = new Map([
  ['home', 'Inbox'],
  ['conversation_unattended', 'Inbox'],
  ['jrc_cockpit', 'JRC Cockpit'],
]);

export const cockpitEntryVisible = (item, account, agent) => {
  const route = item.route_name || item.route;
  if (
    route === 'whatsapp_calling_index' &&
    !navigationEntryVisible('WhatsApp Calling', account)
  )
    return false;
  if (!account?.branef_workspace) return true;
  // Unavailable modules can lack a route. Filter those by their catalog key.
  if (
    ['crm', 'backoffice', 'campaigns'].includes(item.key) ||
    /^(crm_|jrc_campaigns)/.test(route)
  )
    return false;
  if (!agent) return true;
  const name = cockpitModules.get(item.key) || cockpitRoutes.get(route);
  return Boolean(
    name && item.available !== false && navigationEntryVisible(name, account)
  );
};
