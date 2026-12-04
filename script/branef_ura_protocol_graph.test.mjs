import assert from 'node:assert/strict';
import test from 'node:test';
import { createProtocolGreeting, linkProtocolGreeting } from './branef_ura_protocol_graph.mjs';

const catalog = {
  credentialId: 'a1111111-0000-4000-a000-000000000001',
  credentialRevision: 1,
  channelId: 'a1111111-0000-4000-a000-000000000002',
  resourceId: 'a1111111-0000-4000-a000-000000000003',
  resourceRevision: 'a'.repeat(64),
};
const childId = 'a1111111-0000-4000-a000-000000000004';
const fixture = {
  nodes: [
    { id: 'collect_reset' },
    { id: 'q_14833', type: 'message', position: { x: 0, y: 0 }, data: { text: 'Olá!' } },
    { id: 'q_14834', type: 'menu' },
  ],
  edges: [
    { id: 'entry', source: 'collect_reset', port: 'next', target: 'q_14833' },
    { id: 'menu', source: 'q_14833', port: 'next', target: 'q_14834' },
    { id: 'back', source: 'other', port: 'back', target: 'q_14834' },
  ],
};

test('prepares an unbound greeting before the child receives its real ID', () => {
  const graph = createProtocolGreeting(fixture, catalog);
  const next = (id, port) => graph.edges.find(edge => edge.source === id && edge.port === port)?.target;
  const node = id => graph.nodes.find(n => n.id === id);
  let current = next('start', 'next');
  const failurePorts = {
    http: ['client_error', 'server_error', 'timeout', 'unknown'],
    expression: ['error'],
    attribute: ['error', 'timeout'],
  };
  for (const type of ['http', 'expression', 'attribute', 'http', 'expression']) {
    assert.equal(node(current).type, type);
    for (const port of failurePorts[type]) assert.equal(next(current, port), 'q_14833');
    current = next(current, 'success');
  }
  assert.match(node(current).data.text, /Olá![\s\S]*\{\{uraProtocol\}\}/u);
  assert.equal(next(current, 'next'), 'end');
  assert.equal(next('q_14833', 'next'), 'end');
  assert.throws(() => createProtocolGreeting(fixture, { ...catalog, resourceId: undefined }));
});

test('pins the published greeting without changing any menu or return path', () => {
  const root = linkProtocolGreeting(fixture, childId, 2);
  assert.deepEqual(root.edges, fixture.edges);
  assert.equal(root.nodes.length, fixture.nodes.length);
  assert.deepEqual(root.nodes[1].data, { automationId: childId, version: 2, timeoutMs: 30000 });
  assert.equal(fixture.nodes[1].type, 'message');
  assert.throws(() => linkProtocolGreeting(root, childId, 2));
  assert.throws(() => linkProtocolGreeting(fixture, childId, 0));
});

test('exports an unbound draft without invented resource IDs or credentials', () => {
  const draft = createProtocolGreeting(fixture);
  assert.equal(draft.nodes.length, 9);
  for (const node of draft.nodes) {
    for (const key of ['credentialId', 'credentialRevision', 'resourceId', 'resourceRevision', 'channelId']) {
      assert.equal(Object.hasOwn(node.data, key), false);
    }
  }
});
