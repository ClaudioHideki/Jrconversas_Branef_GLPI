// Compiles an approved Broker export offline. The JRC import creates a draft.
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const aliases = {
  'collect.system': 'branef_system', 'collect.profile': 'branef_profile',
  'collect.location': 'branef_location', 'collect.normalized_reason': 'branef_reason',
  'collect.normalized_subject': 'branef_subject', 'collect.impact': 'branef_impact',
  'collect.urgency': 'branef_urgency'
};
const variable = name => aliases[name] || name.replaceAll('.', '_');
const render = value => String(value).replace(/\{\{\s*([\w.]+)\s*\}\}/g, (_, name) => '{{' + variable(name) + '}}');
const literal = value => render(typeof value === 'object' ? JSON.stringify(value) : value);
const positive = value => Number.isSafeInteger(value) && value > 0;

export function compileBranefUra(root, helpers, scope) {
  if (!positive(scope.accountId) || (scope.inboxId !== null && !positive(scope.inboxId))) throw Error('Selecione conta e caixa verificadas.');
  const greeting = root.nodes.find(n => n.id === 'q_14833' && n.type === 'message');
  const menu = root.nodes.find(n => n.id === 'q_14834' && n.type === 'menu');
  if (!greeting?.data.text || !menu || !root.edges.some(e => e.source === greeting.id && e.port === 'next' && e.target === menu.id)) {
    throw Error('Entrada aprovada não encontrada');
  }
  const nodes = [], edges = [];
  let instance = 0;
  function link(source, port, target) {
    if (!target) throw Error('Saída sem destino: ' + source);
    edges.push({ id: 'e' + edges.length, source, port, target });
  }
  function emitGraph(graph, prefix, onReturn, inputs = {}, ancestry = []) {
    const byId = new Map(graph.nodes.map(n => [n.id, n]));
    const outgoing = new Map();
    for (const e of graph.edges) {
      if (!byId.has(e.source) || !byId.has(e.target)) throw Error('Conexão inválida');
      if (!outgoing.has(e.source)) outgoing.set(e.source, new Map());
      const ports = outgoing.get(e.source);
      if (ports.has(e.port)) throw Error('Saída duplicada');
      ports.set(e.port, e.target);
    }
    const starts = graph.nodes.filter(n => n.type === 'start');
    if (starts.length !== 1 || byId.size !== graph.nodes.length) throw Error('Grafo inválido');
    const queue = [starts[0].id], seen = new Set();
    const immutableInput = key => Object.hasOwn(inputs, key) &&
      !graph.nodes.some(n => (['input','variable','menu'].includes(n.type) && n.data.variable === key) || n.data.target === key);
    function add(id, type, data, src) {
      nodes.push({ id, type, data, label: src.label || src.id, position: { x: Math.max(0,src.position?.x || 0), y: Math.max(0,src.position?.y || 0) } });
      if (nodes.length > 2048) throw Error('Fluxo excedeu o limite');
    }
    for (let i = 0; i < queue.length; i++) {
      const source = queue[i];
      if (seen.has(source)) continue;
      seen.add(source);
      const src = byId.get(source), d = src.data, id = prefix + source;
      const ports = outgoing.get(source) || new Map();
      let type = src.type, data = {}, mappings = Array.from(ports, ([port,target]) => [port,target]);
      if (type === 'subflow') {
        const helper = helpers.find(h => h.id === d.automationId && h.version === d.version);
        if (!helper || ancestry.includes(helper.id)) throw Error('Subfluxo ou versão inválida: ' + source);
        const next = ports.get('next');
        if (!next) throw Error('Subfluxo sem retorno');
        if (ports.size !== 1) throw Error('Há uma saída de subfluxo sem equivalente local: ' + source);
        const child = 'h' + (++instance) + '_';
        add(id, 'branef_continue', {}, src);
        let previous = id;
        Object.entries(d.input || {}).forEach(([name,value], idx) => {
          const assigned = child + 'arg' + idx;
          add(assigned, 'variable', { variable: variable(name), value: literal(value) }, src);
          link(previous, 'next', assigned);
          previous = assigned;
        });
        const entry = emitGraph(helper.graph, child, prefix + next, d.input || {}, [...ancestry, helper.id]);
        link(previous, 'next', entry);
        queue.push(next);
        continue;
      }
      switch (type) {
        case 'start': if (prefix) type = 'branef_continue'; break;
        case 'end':
          if (onReturn) { type = 'branef_continue'; link(id, 'next', onReturn); }
          break;
        case 'message':
          if (!prefix && source === greeting.id) type = 'branef_continue';
          else data.text = render(d.text);
          break;
        case 'menu':
        case 'input': {
          const menu = type === 'menu';
          type = menu ? 'branef_menu' : 'branef_input';
          data = { text: render(d.text), variable: variable(d.variable), attempts: d.maxAttempts,
            error: render(d.errorMessage), timeout: menu ? (source === 'q_14834' ? 600 : 0) : d.timeoutSeconds };
          if (menu) {
            data.options = JSON.stringify(d.options);
            if (!prefix && source === 'q_14834') data.greeting = render(greeting.data.text) + '\nProtocolo de atendimento: {{branef_protocol}}';
          }
          else data.format = d.inputType;
          break;
        }
        case 'expression':
          if (d.operation !== 'FIELD') throw Error('Expressão não suportada: ' + d.operation);
          type = 'branef_field';
          data = { source: variable(d.source), field: d.field, target: variable(d.target), error_variable: variable(d.errorVariable) };
          break;
        case 'schedule':
          type = 'branef_schedule'; data = { timezone: d.timezone, weekly: JSON.stringify(d.weekly) }; break;
        case 'variable':
          data = { variable: variable(d.variable), value: literal(d.value) }; break;
        case 'condition':
          data = { field: variable(d.field), value: render(d.value), operator: d.operator }; break;
        case 'switch':
          if (immutableInput(d.variable)) {
            const chosen = d.cases.find(c => c.value === inputs[d.variable]);
            const target = ports.get(chosen ? 'case-' + chosen.id : 'default');
            if (!target) throw Error('Seleção sem destino: ' + source);
            type = 'branef_continue'; mappings = [['next', target]];
          } else {
            const mainChoices = root.nodes.find(n => n.id === 'q_14834').data;
            const cases = d.cases.filter(c => {
              if (d.variable === mainChoices.variable) return mainChoices.options.some(option => option.value === c.value);
              return d.variable !== 'collect.system' || c.value !== 'pgls';
            });
            data.cases = cases.map(c => ({ id: 'case-' + c.id, label: c.label, value: render(c.value), operator: 'equals', field: variable(d.variable) }));
            mappings = mappings.filter(([port]) => port === 'default' || data.cases.some(c => c.id === port))
              .map(([port,target]) => [port === 'default' ? 'fallback' : port,target]);
          }
          break;
        case 'handoff':
          if (d.destination?.accountId !== scope.accountId) throw Error('Destino de outra conta');
          if (d.target.agentId || !positive(scope.teams?.[d.target.teamId])) throw Error('Mapeamento de equipe inválido');
          type = 'assign'; data.team_id = scope.teams[d.target.teamId]; break;
        default: throw Error('Bloco sem conversão: ' + type);
      }
      add(id, type, data, src);
      for (const [port,target] of mappings) { link(id, port, prefix + target); queue.push(target); }
    }
    return prefix + starts[0].id;
  }
  emitGraph(root, '', null);
  if (!nodes.some(n => n.id === menu.id && n.data.greeting)) throw Error('Menu inicial inacessível');
  return { format: 'jrc-flows/2', flow: { engine: 'native', name: 'Branef · Atendimento WhatsApp',
    kind: 'chatbot', graph: { nodes, edges }, settings: { branef_ura_version: 1, branef_first_input_id: 'q_14834',
      inbox_ids: scope.inboxId === null ? [] : [scope.inboxId], trigger: 'message_created', days: [], pause_on_agent: true, pause_on_team: true, restart_on_resolve: true } } };
}

// Scope JSON contains only accountId, inboxId and the verified source-to-JRC team IDs.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [rootPath, helpersPath, scopePath, output] = process.argv.slice(2);
  if (!output) throw Error('Uso: node script/branef_ura_native.mjs raiz.json auxiliares.json escopo.json saida.json');
  const read = path => JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/, ''));
  const result = compileBranefUra(read(rootPath).flow.graph, read(helpersPath).flows, read(scopePath));
  writeFileSync(output, JSON.stringify(result, null, 2) + '\n', { flag: 'wx' });
}
