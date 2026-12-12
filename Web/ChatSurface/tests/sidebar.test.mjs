import test from 'node:test';
import assert from 'node:assert/strict';
import {projectSidebar,projectChatSidebar,projectCodeSidebar,projectCodeSections} from '../sidebar-model.mjs';
const now=Date.parse('2026-10-20T12:00:00Z');
const roots=groups=>groups.flatMap(group=>group.rows);
const all=groups=>roots(groups).flatMap(row=>[row,...row.children]);
const sessions=[
 {id:'chat',title:'问候',type:'chat',updatedAt:now-1000,createdAt:now-10000},
 {id:'code',title:'渲染器',type:'code',updatedAt:now-2*86400000,unread:true,createdAt:now-20000},
 {id:'archive',title:'归档',type:'chat',updatedAt:now,archived:true},
 {id:'pin',title:'置顶',type:'chat',updatedAt:now-40*86400000,pinned:true}
];
test('custom sections retain empty folders, filters and call ownership without mutating histories',()=>{
 const input=[...histories,{id:'grouped',title:'Grouped',type:'code',group:'Client',updatedAt:now}];
 const before=JSON.stringify(input),groups=projectCodeSections(input,[],{},now,'en-US',['Empty','Client']);
 assert.deepEqual(groups.slice(0,2).map(g=>g.section),['Empty','Client']);
 assert.equal(groups[0].rows.length,0);assert.deepEqual(groups[1].rows.map(r=>r.id),['grouped']);
 assert.equal(all(groups).length,input.length);assert.equal(JSON.stringify(input),before);
 assert.ok(groups.find(g=>g.id==='calls').rows.some(r=>r.id==='call-new'&&r.children[0].id==='worker-new'));
 assert.equal(projectCodeSections(input,[],{type:'chat'},now,'en-US',['Client'])[0].rows.length,0);
});
test('full child sessions follow their real parent across sections; orphans and cycles remain reachable',()=>{
 const rows=[{id:'parent',type:'code',title:'Parent',group:'A'},{id:'child',type:'code',title:'Child',workParentID:'parent',group:'B'},
  {id:'grandchild',type:'code',title:'Grandchild',workParentID:'child'},{id:'orphan',type:'code',title:'Orphan',workParentID:'gone'}];
 const groups=projectCodeSections(rows,[],{},now,'en-US',['A','B']);
 assert.equal(groups[0].rows[0].children[0].children[0].id,'grandchild');assert.equal(groups[1].rows.length,0);
 assert.ok(roots(groups).some(r=>r.id==='orphan'));
 const cycle=projectCodeSections([{id:'a',type:'code',workParentID:'b'},{id:'b',type:'code',workParentID:'a'}]);
 assert.equal(roots(cycle).length,2);
});
test('sidebar filters durable type/status/activity and keeps pin order',()=>{
 assert.deepEqual(roots(projectSidebar(sessions,{},now)).map(r=>r.id),['pin','chat','code']);
 assert.deepEqual(roots(projectSidebar(sessions,{type:'code'},now)).map(r=>r.id),['code']);
 assert.deepEqual(roots(projectSidebar(sessions,{status:'archived'},now)).map(r=>r.id),['archive']);
 assert.deepEqual(roots(projectSidebar(sessions,{activity:1},now)).map(r=>r.id),['pin','chat']);
});
test('grouping and creation sorting use metadata rather than display names',()=>{
 const groups=projectSidebar(sessions,{group:'unread'},now);
 assert.deepEqual(groups.map(g=>g.id),['pinned','read','unread']);
 assert.deepEqual(roots(projectSidebar(sessions.filter(r=>!r.pinned),{sort:'created'},now)).map(r=>r.id),['chat','code']);
 assert.equal(sessions[0].id,'chat');
});
test('generated group names are localizable while custom and project names stay user content',()=>{
 assert.equal(projectSidebar(sessions,{group:'date'},now,'en-US').find(g=>g.id==='today').labelKey,'今天');
 const project=projectSidebar([{id:'a',title:'A',project:'p',projectName:'今天'}],{group:'project'},now,'ja-JP')[0];
 assert.equal(project.label,'今天');assert.equal(project.labelKey,undefined);
 const custom=projectSidebar([{id:'a',title:'A',group:'对话'}],{group:'custom'},now,'en-US')[0];assert.equal(custom.label,'对话');assert.equal(custom.labelKey,undefined);
});
const histories=[
 {id:'daily',title:'聊 Code 和电话',type:'chat',updatedAt:now},
 {id:'call-old',title:'同名电话',type:'call',updatedAt:now-5*86400000},
 {id:'call-new',title:'同名电话',type:'call',updatedAt:now-1000,pinned:true},
 {id:'worker-old',title:'整理笔记',type:'code',callParentID:'call-old',project:'/project',updatedAt:now-1},
 {id:'worker-new',title:'整理笔记',type:'task',callParentID:'call-new',updatedAt:now},
 {id:'standalone',title:'Code',type:'code',updatedAt:now},
 {id:'project-code',title:'项目 Code',type:'code',project:'/project',updatedAt:now}
];
test('every projection nests call workers by durable parent, never title, mode or workspace',()=>{
 const before=JSON.stringify(histories);
 for(const group of ['none','date','type','project','unread','custom']){
  const projected=projectSidebar(histories,{group},now),calls=projected.find(g=>g.id==='calls');
  assert.equal(calls.labelKey,'通话');assert.equal(calls.icon,'Phone');
  assert.deepEqual(calls.rows.map(r=>[r.id,r.children.map(c=>c.id)]),[['call-new',['worker-new']],['call-old',['worker-old']]]);
  assert.equal(projected.filter(g=>g.id!=='calls').flatMap(g=>g.rows).some(r=>r.callParentID||r.type==='call'),false);
  assert.equal(new Set(all(projected).map(r=>r.id)).size,histories.length);
 }
 assert.equal(JSON.stringify(histories),before,'Projection mutated source histories');
});
test('both modes reserve Code for independent Code conversations, including those without a project',()=>{
 const chat=projectChatSidebar(histories,{},now),code=projectCodeSidebar(histories,[{path:'/empty',name:'Empty'}],{},now);
 for(const groups of [chat,code]){
  assert.deepEqual(groups.find(g=>g.id==='daily').rows.map(r=>r.id),['daily']);
  assert.equal(groups.find(g=>g.id==='daily').icon,'Chat');
  assert.equal(groups.find(g=>g.id==='calls').icon,'Phone');
  assert.deepEqual(groups.find(g=>g.id==='calls').rows.map(r=>r.children.map(c=>c.id)),[['worker-new'],['worker-old']]);
 }
 assert.deepEqual(chat.find(g=>g.id==='code-history').rows.map(r=>r.id),['project-code','standalone']);
 assert.deepEqual(code.find(g=>g.id==='code-history').rows.map(r=>r.id),['standalone']);
 assert.deepEqual(code.find(g=>g.id==='/project').rows.map(r=>r.id),['project-code']);
 assert.equal(code.find(g=>g.id==='/empty').rows.length,0);
 assert.equal(projectChatSidebar([]).length,0);
});
test('Bot histories keep their own category, filters and durable ownership in every sidebar projection',()=>{
 const rows=[...histories,{id:'bot',title:'同事',type:'bot',botID:'canonical-bot',updatedAt:now},
  {id:'bot-room',title:'群聊记录',type:'bot',botRoomID:'canonical-room',updatedAt:now-1},
  {id:'bot-call-worker',title:'通话任务',type:'bot',callParentID:'call-new',updatedAt:now},
  {id:'archived-bot',title:'归档记录',type:'bot',archived:true,updatedAt:now}];
 const before=JSON.stringify(rows);
 for(const project of [projectChatSidebar,(rows,settings,time)=>projectCodeSidebar(rows,[{path:'/project',name:'Project'}],settings,time)]){
  const groups=project(rows,{},now),bots=groups.find(g=>g.id==='bots');
  assert.equal(bots.label,'Bot');assert.equal(bots.icon,'Bot');
  assert.deepEqual(bots.rows.map(r=>r.id),['bot','bot-room']);
  assert(!groups.filter(g=>g.id!=='bots').flatMap(g=>g.rows).some(r=>r.id==='bot'||r.id==='bot-room'));
  assert.deepEqual(roots(project(rows,{type:'bot'},now)).map(r=>r.id),['bot','bot-room']);
  assert.deepEqual(roots(project(rows,{type:'bot',status:'archived'},now)).map(r=>r.id),['archived-bot']);
  assert(groups.find(g=>g.id==='calls').rows.some(r=>r.children.some(c=>c.id==='bot-call-worker')));
 }
 for(const group of ['none','type','date','project','unread','custom'])assert.deepEqual(projectSidebar(rows,{group},now).find(g=>g.id==='bots').rows.map(r=>r.id),['bot','bot-room']);
 assert.equal(JSON.stringify(rows),before);
});
test('call/task filters keep parent context while Code excludes call workers',()=>{
 for(const project of [projectChatSidebar,(rows,settings,now)=>projectCodeSidebar(rows,[],settings,now)]){
  assert.deepEqual(all(project(histories,{type:'call'},now)).map(r=>r.id),['call-new','worker-new','call-old','worker-old']);
  assert.deepEqual(all(project(histories,{type:'task'},now)).map(r=>r.id),['call-new','worker-new','call-old','worker-old']);
  assert.deepEqual(new Set(all(project(histories,{type:'code'},now)).map(r=>r.id)),new Set(['standalone','project-code']));
  assert.deepEqual(all(project(histories,{type:'chat'},now)).map(r=>r.id),['daily']);
 }
});
test('desktop pet histories and their task branches are independent from call filters',()=>{
 const rows=[...histories,{id:'pet',title:'桌宠聊天',type:'companion',updatedAt:now},
  {id:'pet-worker',title:'桌宠任务',type:'code',callParentID:'pet',updatedAt:now}];
 for(const project of [projectChatSidebar,(rows,settings,now)=>projectCodeSidebar(rows,[],settings,now)]){
  const groups=project(rows,{},now),pet=groups.find(g=>g.id==='companion');
  assert.equal(pet.labelKey,'桌宠');
  assert.deepEqual(pet.rows.map(row=>[row.id,row.children.map(child=>child.id)]),[['pet',['pet-worker']]]);
  assert.deepEqual(all(project(rows,{type:'companion'},now)).map(row=>row.id),['pet','pet-worker']);
  assert.ok(all(project(rows,{type:'call'},now)).every(row=>!row.id.startsWith('pet')));
  assert.ok(all(project(rows,{type:'task'},now)).some(row=>row.id==='pet-worker'));
 }
});
test('active child keeps old/archived parent as context; archive and activity still filter individual workers',()=>{
 const rows=[...histories.map(r=>r.id==='call-old'?{...r,archived:true}:r),{id:'archived-worker',title:'旧任务',type:'code',callParentID:'call-new',archived:true,updatedAt:now}];
 const active=projectChatSidebar(rows,{activity:1},now);
 assert.deepEqual(all(active).filter(r=>r.callParentID).map(r=>r.id),['worker-new','worker-old']);
 const archive=projectChatSidebar(rows,{status:'archived'},now);
 assert.deepEqual(all(archive).map(r=>r.id),['call-new','archived-worker','call-old']);
});
test('missing/deleted parent never moves a surviving worker into Code; deleted worker leaves no stale child',()=>{
 const orphan=projectCodeSidebar(histories.filter(r=>r.id!=='call-old'),[],{},now);
 assert.ok(orphan.find(g=>g.id==='calls').rows.some(r=>r.id==='worker-old'));
 assert.ok(!orphan.find(g=>g.id==='code-history').rows.some(r=>r.id==='worker-old'));
 const removed=projectChatSidebar(histories.filter(r=>r.id!=='worker-old'),{},now);
 assert.deepEqual(roots(removed).find(r=>r.id==='call-old').children,[]);
});

test('empty history categories disappear in both modes, including after filtering or deleting the last row',()=>{
 const projects=[{path:'/empty',name:'Empty'}];
 for(const settings of [{},{type:'call'},{type:'code'},{status:'archived'},{activity:1}]){
  assert.deepEqual(projectChatSidebar([],settings,now),[]);
  const code=projectCodeSidebar([],projects,settings,now);
  assert.deepEqual(code.map(g=>g.id),['/empty']);
  assert.equal(code[0].project,true);
 }
 for(const row of [{id:'one',title:'One',type:'chat',updatedAt:now},{id:'one',title:'One',type:'call',updatedAt:now},{id:'one',title:'One',type:'code',updatedAt:now},{id:'one',title:'One',type:'bot',updatedAt:now}]){
  for(const project of [projectChatSidebar,(rows,settings,time)=>projectCodeSidebar(rows,projects,settings,time)]){
   assert.equal(project([row],{},now).filter(g=>!g.project).length,1);
   assert.equal(project([],{},now).filter(g=>!g.project).length,0);
   assert.equal(project([row],{status:'archived'},now).filter(g=>!g.project).length,0);
  }
 }
});
