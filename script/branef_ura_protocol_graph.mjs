import assert from 'node:assert/strict';

const uuid = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/iu;

function originalGreeting(root) {
  const greeting = root.nodes.find(node => node.id === 'q_14833');
  const menu = root.nodes.find(node => node.id === 'q_14834');
  assert.equal(greeting?.type, 'message');
  assert.equal(menu?.type, 'menu');
  const entries = root.edges.filter(edge => edge.source === 'collect_reset' && edge.port === 'next');
  assert.equal(entries.length, 1);
  assert.equal(entries[0].target, greeting.id);
  assert.ok(root.edges.some(edge => edge.source === greeting.id && edge.port === 'next' && edge.target === menu.id));
  return greeting;
}

// Import and publish this unbound child first, using the destination's actual catalog.
export function createProtocolGreeting(original, catalog) {
  const greeting = originalGreeting(original);
  let httpResource = {};
  let conversationResource = {};
  if (catalog) {
    const { credentialId, credentialRevision, channelId, resourceId, resourceRevision } = catalog;
    for (const id of [credentialId, channelId, resourceId]) assert.match(id, uuid);
    assert.ok(Number.isSafeInteger(credentialRevision) && credentialRevision > 0);
    assert.match(resourceRevision, /^[\da-f]{64}$/u);
    httpResource = { credentialId, credentialRevision };
    conversationResource = { channelId, resourceId, resourceRevision };
  }
  const endpoint = 'https://branef.jrcws.cloud/api/v1/branef/ura_protocol/';
  const request = (path, target, queryParameters = {}) => ({
    httpConfigVersion: 1, method: 'GET', ...httpResource, url: endpoint + path,
    queryParameters, target, timeoutMs: 5000, maxResponseBytes: 1024, retryAttempts: 0
  });
  const body = (source, target) => ({
    configVersion: 2, source, operation: 'FIELD', field: 'body', target, errorVariable: 'uraProtocolError'
  });
  const steps = [
    ['ura_challenge', 'http', 'Iniciar consulta do protocolo', request('challenge', 'uraChallengeResponse')],
    ['ura_extract_challenge', 'expression', 'Ler referência da entrada', body('uraChallengeResponse', 'uraChallenge')],
    ['ura_bind_challenge', 'attribute', 'Vincular a entrada ao atendimento', {
      conversationEffectVersion: 2, operation: 'attribute', ...conversationResource,
      valueSource: { kind: 'VARIABLE', variable: 'uraChallenge' }, target: 'uraBindResult', timeoutMs: 5000
    }],
    ['ura_lookup_protocol', 'http', 'Consultar protocolo do atendimento',
      request('lookup', 'uraProtocolResponse', { challenge: '{{uraChallenge}}' })],
    ['ura_extract_protocol', 'expression', 'Ler protocolo do JRC', body('uraProtocolResponse', 'uraProtocol')],
    ['ura_greet_protocol', 'message', 'Informar protocolo na saudação', {
      text: greeting.data.text + '\nSeu protocolo de atendimento é {{uraProtocol}}.'
    }]
  ];
  const errors = { http: ['client_error', 'server_error', 'timeout', 'unknown'], expression: ['error'], attribute: ['error', 'timeout'], message: [] };
  // Keep the existing 299 root edges. The greeting is a versioned, unbound child.
  const fallback = structuredClone(greeting);
  const graph = {
    nodes: [
      { id: 'start', type: 'start', label: 'Entrada', position: { x: 0, y: 0 }, data: {} },
      fallback,
      { id: 'end', type: 'end', label: 'Retornar ao menu', position: { x: 1600, y: 0 }, data: {} }
    ],
    edges: [
      { id: 'entry', source: 'start', port: 'next', target: steps[0][0] },
      { id: 'fallback', source: fallback.id, port: 'next', target: 'end' }
    ]
  };

  for (const [index, [id, type, label, data]] of steps.entries()) {
    assert.ok(!graph.nodes.some(node => node.id === id));
    const position = { x: greeting.position.x + index * 260, y: greeting.position.y - 220 };
    graph.nodes.push({ id, type, label, position, data });
    const connect = (port, target) => graph.edges.push({ id: id + '-' + port, source: id, port, target });
    connect(type === 'message' ? 'next' : 'success', steps[index + 1]?.[0] ?? 'end');
    for (const port of errors[type]) connect(port, greeting.id);
  }
  return graph;
}

// Use the ID and version confirmed by the Broker after child publication.
export function linkProtocolGreeting(original, childId, childVersion) {
  assert.match(childId, uuid);
  assert.ok(Number.isSafeInteger(childVersion) && childVersion > 0);
  const root = structuredClone(original);
  const greeting = originalGreeting(root);
  greeting.type = 'subflow';
  greeting.label = 'Saudação com protocolo';
  greeting.data = { automationId: childId, version: childVersion, timeoutMs: 30000 };
  return root;
}
