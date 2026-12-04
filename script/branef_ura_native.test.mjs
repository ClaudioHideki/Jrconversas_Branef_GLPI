import assert from 'node:assert/strict';
import test from 'node:test';
import { compileBranefUra } from './branef_ura_native.mjs';

const node = (id, type, data = {}) => ({ id, type, label: id, position: { x: 0, y: 0 }, data });
const edge = (source, port, target) => ({ id: [source, port].join('_'), source, port, target });
const scope = { accountId: 71, inboxId: 8, teams: { 4: 9 } };
const graph = {
  nodes: [node('entry', 'start'), node('q_14833', 'message', { text: 'Bem-vindo' }),
    node('q_14834', 'menu', { menuConfigVersion: 2, text: 'Escolha', options: [{ value: '1', label: 'Ajuda' }],
      maxAttempts: 3, errorMessage: 'Opção inválida', variable: 'choice_1' }),
    node('helper', 'subflow', { automationId: 'helper-key', version: 2, input: { 'collect.step': 'confirmar' } }),
    node('handoff', 'handoff', { target: { teamId: 4 }, destination: { accountId: 71, inboxId: 3 } }), node('done', 'end')],
  edges: [edge('entry', 'next', 'q_14833'), edge('q_14833', 'next', 'q_14834'), edge('q_14834', 'option-1', 'helper'),
    edge('q_14834', 'exhausted', 'handoff'), edge('helper', 'next', 'done')]
};
const helper = { id: 'helper-key', version: 2, graph: { nodes: [node('start', 'start'),
  node('msg', 'message', { text: 'Você escolheu {{collect.step}}' }), node('end', 'end')],
  edges: [edge('start','next','msg'), edge('msg','next','end')] } };

test('builds an unbound native JRC flow for the explicitly mapped inbox with no external requests', () => {
  const out = compileBranefUra(graph, [helper], scope);
  assert.equal(out.format, 'jrc-flows/2');
  assert.equal(out.flow.engine, 'native');
  assert.deepEqual(out.flow.settings.inbox_ids, [8]);
  const { nodes, edges } = out.flow.graph;
  assert.equal(nodes.find(n => n.id === 'q_14833').type, 'branef_continue');
  assert.match(nodes.find(n => n.id === 'q_14834').data.greeting, /Bem-vindo.*\{\{branef_protocol\}\}/s);
  assert.equal(nodes.find(n => n.id === 'q_14834').data.timeout, 600);
  assert.equal(nodes.find(n => n.id === 'handoff').data.team_id, 9);
  assert.ok(nodes.some(n => n.data.value === 'confirmar'));
  assert.ok(nodes.some(n => n.data.text === 'Você escolheu {{collect_step}}'));
  assert.ok(nodes.every(n => !['http','webhook','subflow'].includes(n.type)));
  assert.ok(edges.every(e => nodes.some(n => n.id === e.source) && nodes.some(n => n.id === e.target)));
  assert.equal(graph.nodes[1].data.text, 'Bem-vindo');
});

test('rejects missing subflow versions, unmapped teams and cross-account handoffs', () => {
  assert.throws(() => compileBranefUra(graph, [{ ...helper, version: 1 }], scope), /versão/);
  assert.throws(() => compileBranefUra(graph, [helper], { ...scope, teams: {} }), /equipe/);
  assert.throws(() => compileBranefUra(graph, [helper], { ...scope, accountId: 12 }), /conta/);
  const withRecovery = { ...graph, edges: [...graph.edges, edge('helper','error','handoff')] };
  assert.throws(() => compileBranefUra(withRecovery, [helper], scope), /saída de subfluxo/);
});

test('can prepare a draft before the direct Meta inbox exists, without selecting another inbox', () => {
  assert.deepEqual(compileBranefUra(graph, [helper], { ...scope, inboxId: null }).flow.settings.inbox_ids, []);
  assert.throws(() => compileBranefUra(graph, [helper], { ...scope, inboxId: 0 }), /caixa/);
});
