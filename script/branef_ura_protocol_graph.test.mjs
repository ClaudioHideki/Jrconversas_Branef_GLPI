import assert from 'node:assert/strict';
import test from 'node:test';
import { withEntryProtocol } from './branef_ura_protocol_graph.mjs';
const config = {
  credentialId: 'a1111111-0000-4000-a000-000000000001', credentialRevision: 1,
  childId: 'a1111111-0000-4000-a000-000000000004', childVersion: 1,
  channelId: 'a1111111-0000-4000-a000-000000000002',
  resourceId: 'a1111111-0000-4000-a000-000000000003', resourceRevision: 'a'.repeat(64)
};
const fixture = {
  nodes: [{id:'collect_reset'}, {id:'q_14833',type:'message',position:{x:0,y:0},data:{text:'Olá!'}}, {id:'q_14834',type:'menu'}],
  edges: [{id:'entry',source:'collect_reset',port:'next',target:'q_14833'},
    {id:'menu',source:'q_14833',port:'next',target:'q_14834'}, {id:'back',source:'other',port:'back',target:'q_14834'}]
};
test('binds lookup to this entry and preserves regular menu on service failures', () => {
  const { root, child: graph } = withEntryProtocol(fixture,config);
  assert.deepEqual(root.edges,fixture.edges);
  assert.equal(root.nodes.find(n=>n.id==="q_14833").data.automationId,config.childId);
  const next=(node,port)=>graph.edges.find(edge=>edge.source===node && edge.port===port)?.target;
  const node=id=>graph.nodes.find(n=>n.id===id);
  let id=next('start','next');
  for(const expected of ['http','expression','attribute','http','expression']) {
    assert.equal(node(id).type,expected);
    for(const port of expected==='http'?['client_error','server_error','timeout','unknown']:expected==='attribute'?['error','timeout']:['error']) assert.equal(next(id,port),'q_14833');
    id=next(id,'success');
  }
  assert.match(node(id).data.text,/Olá![\s\S]*\{\{uraProtocol\}\}/u);
  assert.equal(next(id,'next'),'end');
  assert.equal(next('q_14833','next'),'end');
  assert.equal(fixture.edges[0].target,'q_14833');
  assert.throws(()=>withEntryProtocol(root,config));
  assert.throws(()=>withEntryProtocol(fixture,{...config,resourceId:undefined}));
});
