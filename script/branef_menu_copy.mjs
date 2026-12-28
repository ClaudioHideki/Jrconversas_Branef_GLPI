// Offline only. Read a fresh export and write to a new file.
import { readFileSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const changes = [
  ['miro_sivisa_city', 'Em qual município deseja atendimento?', '📍 SIVISA+\nEm qual município você precisa de ajuda?'],
  ...['q_14896', 'q_14897'].map(id => [id, 'Selecione seu perfil de acesso, por favor:', 'Para mostrar as opções certas, me diga como você usa o sistema.']),
  ['q_14254', 'Qual a sua dúvida? 🥰', '💬 PGCP\nCom o que você precisa de ajuda? Envie o número da opção.'],
  ['q_10414', 'Como podemos ajuda-lo(a)?', '💬 SISVISA Bahia\nQual é sua dúvida? Envie o número da opção.'],
  ['q_9890', 'Digite o número da opção que deseja informação:', '💬 SIVISA+\nEscolha o assunto mais próximo da sua dúvida. Envie só o número.'],
  ['miro_maringa_menu', 'Como podemos ajudar no SIVISA+ Maringá?', '💬 SIVISA+ · Maringá\nQual é sua dúvida? Envie o número da opção.'],
  ['pgcp_secretaria', 'Para qual secretaria deseja atendimento?', '📍 PGCP\nQual secretaria está ligada ao seu pedido?'],
  ['collect_offer', 'Você pediu atendimento para {{collect.system_label}} / {{collect.location_label}}. Posso adiantar os dados para a equipe. Como prefere continuar?', '📋 {{collect.system_label}} · {{collect.location_label}}\nPosso adiantar seu pedido para a equipe. Como prefere seguir?'],
  ['collect_reason', 'Qual é o motivo do atendimento?', 'O que aconteceu? Escolha a opção mais próxima do seu caso.'],
  ...['collect_identity_kind', 'direct_identity_kind'].map(id => [id, 'Para falar com a equipe, o documento e o e-mail são obrigatórios. Qual documento você vai informar?', 'Antes de chamar a equipe, preciso de um documento e do seu e-mail para retorno. Qual documento você vai usar?']),
];

const [, , source, destination] = process.argv;
assert(source && destination, 'Informe a exportação e um novo arquivo de saída.');
const original = JSON.parse(readFileSync(source, 'utf8').replace(/^\uFEFF/, ''));
const draft = structuredClone(original);
const variables = text => text.match(/{{[^{}]+}}/g);
for (const [id, from, to] of changes) {
  const matches = draft.flow.graph.nodes.filter(n => n.id === id);
  assert.equal(matches.length, 1, id);
  const [node] = matches;
  assert.equal(node.type, 'menu', id);
  assert.equal(node.data.text, from, 'Revisar o menu ' + id);
  assert.deepEqual(variables(from), variables(to), id);
  node.data.text = to;
}
const restored = structuredClone(draft);
for (const [id, from] of changes) {
  restored.flow.graph.nodes.find(n => n.id === id).data.text = from;
}
assert.deepEqual(restored, original);
writeFileSync(destination, JSON.stringify(draft, null, 2) + '\n', { flag: 'wx' });
console.log('Prévia local criada. Menus revisados', changes.length);
