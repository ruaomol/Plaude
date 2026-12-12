// Local regression harness for the exact production bundle. No user transcript,
// arbitrary files, model credentials or native actions are exposed by this server.
import http from 'node:http';
import {decisionFixture} from './decision-fixtures.mjs';
import fs from 'node:fs';
import path from 'node:path';
const bundle=path.resolve(new URL('../../.build/ChatSurface/',import.meta.url).pathname);
const reference=path.resolve(new URL('../../.build/ChatReference/',import.meta.url).pathname);
const fixture={sessionID:'render-regression',items:[{id:'u',kind:'user',text:'渲染回归测试：段落、表格和文件交付。'},{id:'tool',kind:'tool',toolName:'write_file',label:'Created a file',subject:'interface-comparison-test.html',status:'completed',detail:'Created a local fixture.'},{id:'r',kind:'assistant',text:'界面对照测试。这里是 **加粗**、*斜体* 和 `inline code`。\n\n第二个完整段落，保持原版行高与段间距。\n\n| 项目 | 状态 |\n| --- | --- |\n| 文件卡 | 已生成 |'}],files:{u:[{id:'fixture-file',name:'interface-comparison-test.html',title:'Interface comparison test',ext:'html',displayType:'Code · HTML',appName:'ego lite'}]},attachments:{},answers:{},questions:[],font:'serif',textSize:16,busy:false,dark:false};
const intelligentFixture=JSON.parse(fs.readFileSync(new URL('../../Tests/Fixtures/intelligent-ui.json',import.meta.url),'utf8'));
const bootstrapFor=f=>`window.webkit={messageHandlers:{chat:{postMessage(message){window.__actions??=[];window.__actions.push(message);if(message.action==='ready')requestAnimationFrame(()=>window.plaudeUpdate(${JSON.stringify(f)}));}}}};`;
// Tools scene: exercises the expanded timeline rows (Bash request/response and a
// structured tool exchange) so renderer styling can be compared with the
// original desktop surface without a live session.
const toolsFixture={...fixture,items:[
  ...fixture.items,
  {id:'bash1',kind:'tool',toolName:'terminal',label:'Ran a command',status:'completed',pending:false,
   command:'ls -la ~/dsh-meme | head -6; echo "=== 目录 ==="; dsh-meme list',
   request:JSON.stringify({command:'ls -la ~/dsh-meme | head -6; echo "=== 目录 ==="; dsh-meme list',description:'List meme library'},null,2),
   detail:'terminal result\n\n- **output:** total 0\ndrwx------@ 9 example staff 288 Oct 21 17:52 .\nvery-long-file-name-1234567890\n\n- **exit_code:** 0\n- **approval:** Command was flagged (script execution via heredoc) and auto-approved by smart approval.'},
  {id:'tool2',kind:'tool',toolName:'read_file',label:'Read a file',subject:'SKILL.md',status:'completed',pending:false,
   request:'{\n  "path": "productivity/docx/SKILL.md"\n}',
   detail:'Request\n{\n  "path": "productivity/docx/SKILL.md"\n}\nResponse\ndifferent 10395 vs 6921 productivity/docx/SKILL.md'},
  {id:'patch1',kind:'tool',toolName:'patch',label:'已编辑文件',subject:'Identity.md',status:'completed',pending:false,
   request:JSON.stringify({path:'/Users/example/plaude/Resources/Identity.md',old_string:'old',new_string:'new'},null,2),
   detail:'✅ patch completed for\n`/Users/example/plaude/Resources/Identity.md`\nFiles: `/Users/example/plaude/Resources/Identity.md`'},
  {id:'ansi1',kind:'tool',toolName:'terminal',label:'Ran a command',status:'completed',pending:false,
   request:JSON.stringify({command:'printf colored-output'},null,2),detail:'terminal result\n\n- **output:** normal \u001b[31merror\u001b[0m and \u001b[32msuccess\u001b[0m\n- **exit_code:** 0'},
  {id:'future1',kind:'tool',toolName:'mcp__future__inspect',label:'Future plugin tool',status:'completed',pending:false,
   request:JSON.stringify({input:'<script>literal</script>',values:[true,7,null]},null,2),detail:'{"status":"ok","literal":"**not Markdown**"}'}
]};
const sidebarFixture={scene:'sidebar',connected:true,approvalMode:'smart',accountName:'本地工作区',version:'0.1.0',mode:'chat',page:'conversation',selectedID:'s1',settings:{type:'all',status:'active',activity:0,group:'none',sort:'recency'},sessions:[{id:'s1',title:'日常问候',type:'chat',updatedAt:'2026-10-20T11:00:00Z'},{id:'s2',title:'一个很长的中英文标题 Typography 与原版渐隐和悬停操作按钮',type:'chat',updatedAt:'2026-10-20T10:00:00Z'},{id:'s3',title:'代码渲染器逆向调研',type:'code',unread:true,updatedAt:'2026-10-19T10:00:00Z'},{id:'s4',title:'已归档对话',type:'chat',archived:true,updatedAt:'2026-10-18T10:00:00Z'}]};
const server=http.createServer((request,response)=>{
  const uri=new URL(request.url,'http://localhost');
  if(uri.pathname==='/companion-bootstrap.js'){
    const state={sessionID:'companion-qa',generation:'native-fixture',locale:'zh-CN',dark:uri.searchParams.get('theme')==='dark',files:[],usage:{inputTokens:1400,outputTokens:64},translations:[{id:'translation',source:'Hello, little crab.',text:'你好，小螃蟹。',running:false}],items:[{id:'u',kind:'user',text:'把刚才的选文整理成一个表格，文件做好了告诉我。'},{id:'tool',kind:'tool',toolName:'read_file',label:'读取文件',subject:'notes.md',request:'{"path":"notes.md"}',status:'completed',pending:false,detail:'A synthetic source fixture.'},{id:'r',kind:'assistant',text:'整理好了。\n\n| 内容 | 结果 |\n| --- | --- |\n| 选文 | 已整理 |\n| 后台任务 | 可以继续补充 |\n\n支持 **Markdown**、`代码`和公式 $x^2+y^2$。'}]};
    response.writeHead(200,{'Content-Type':'text/javascript'});response.end(`window.webkit={messageHandlers:{companion:{postMessage(message){window.__actions??=[];window.__actions.push(message);if(message.action==='ready')requestAnimationFrame(()=>window.plaudeCompanionUpdate(${JSON.stringify(state)}));}}}};`);return;
  }

  if(uri.pathname==='/decisions-bootstrap.js'){
    response.writeHead(200,{'Content-Type':'text/javascript'});response.end(decisionFixture(uri));return;
  }

  if(uri.pathname==='/sidebar-bootstrap.js'){
    const state=uri.searchParams.get('scene')?{...sidebarFixture,scene:uri.searchParams.get('scene'),document:uri.searchParams.get('document')||'guide'}:uri.searchParams.get('popup')?{...sidebarFixture,scene:'popup',popup:uri.searchParams.get('popup'),popupID:'qa',anchor:{x:270,y:90,width:24,height:24},row:sidebarFixture.sessions[0]}:sidebarFixture;
    response.writeHead(200,{'Content-Type':'text/javascript'});response.end(`window.__sidebarFixture=${JSON.stringify(state)};window.webkit={messageHandlers:{sidebar:{postMessage(message){window.__actions??=[];window.__actions.push(message);if(message.action==='ready')requestAnimationFrame(()=>window.plaudeSidebarUpdate(window.__sidebarFixture));if(message.action==='mode'){window.__sidebarFixture={...window.__sidebarFixture,mode:message.value};window.plaudeSidebarUpdate(window.__sidebarFixture);}if(message.action==='close'){window.__sidebarFixture.scene='sidebar';window.plaudeSidebarUpdate(window.__sidebarFixture);}if(message.action==='account'&&['language','shortcuts'].includes(message.value)){window.__sidebarFixture.scene='accountDocument';window.__sidebarFixture.document=message.value;window.plaudeSidebarUpdate(window.__sidebarFixture);}if(message.action==='accountClose'){window.__sidebarFixture.scene='sidebar';window.plaudeSidebarUpdate(window.__sidebarFixture);}if(message.action==='filter'){window.__sidebarFixture.settings[message.key]=message.key==='activity'?Number(message.value):message.value;window.plaudeSidebarUpdate(window.__sidebarFixture);}if(message.action==='popup'){window.__sidebarFixture={...window.__sidebarFixture,scene:'popup',popup:message.value,popupID:Date.now(),anchor:message.anchor,row:window.__sidebarFixture.sessions.find(row=>row.id===message.id)};window.plaudeSidebarUpdate(window.__sidebarFixture);}}}}};`);return;
  }
  if(uri.pathname==='/bootstrap.js'){
    response.writeHead(200,{'Content-Type':'text/javascript'});
    if(uri.searchParams.get('scene')==='intelligent')response.end(`window.__intelligentFixture=${JSON.stringify(intelligentFixture)};window.webkit={messageHandlers:{chat:{postMessage(message){window.__actions??=[];window.__actions.push(message);if(message.action==='ready')requestAnimationFrame(()=>window.plaudeUpdate(window.__intelligentFixture));if(message.action==='intelligentUI'){if(message.operation==='state')window.__intelligentFixture.intelligentStates[message.value+':'+message.blockIndex]={programID:message.programID,state:message.state};queueMicrotask(()=>window.plaudeIntelligentResult({...message,success:true}));}}}}};`);
    else response.end(bootstrapFor(uri.searchParams.get('scene')==='tools'?toolsFixture:fixture));return;
  }
  const isSurface=uri.pathname.startsWith('/surface/'),root=isSurface?bundle:reference;
  const relative=isSurface?uri.pathname.slice(9):uri.pathname.startsWith('/reference/')?uri.pathname.slice(11):uri.pathname.slice(1);
  const file=path.resolve(root,relative||'index.html'),ext=path.extname(file);
  if(!file.startsWith(root+'/')||!['.html','.css','.js','.mjs','.woff','.woff2','.ttf','.svg','.png'].includes(ext)||!fs.existsSync(file)){response.writeHead(404);response.end();return;}
  let bytes=fs.readFileSync(file);
  if(['.html','.css','.js','.mjs'].includes(ext)){
    let text=bytes.toString().replaceAll('plaude-chat://reference/','/reference/').replaceAll('plaude-chat://surface/','/surface/');
    if(ext==='.html')text=text.replace(/script-src plaude-chat:/g,"script-src 'self'").replace(/style-src plaude-chat:/g,"style-src 'self'").replace(/img-src plaude-chat:/g,"img-src 'self'").replace(/font-src plaude-chat:/g,"font-src 'self'").replace('<script src="/surface/chat.js">','<script src="/bootstrap.js'+(uri.searchParams.has('scene')?'?scene='+encodeURIComponent(uri.searchParams.get('scene')):'')+'"></script><script src="/surface/chat.js">').replace('<script src="/surface/decisions.js">','<script src="/decisions-bootstrap.js'+uri.search+'"></script><script src="/surface/decisions.js">').replace('<script src="/surface/sidebar.js">','<script src="/sidebar-bootstrap.js'+uri.search+'"></script><script src="/surface/sidebar.js">');
    if(ext==='.html')text=text.replace('<script src="/surface/companion.js">','<script src="/companion-bootstrap.js'+uri.search+'"></script><script src="/surface/companion.js">');
    bytes=Buffer.from(text);
  }
  response.writeHead(200,{'Content-Type':{'.html':'text/html','.js':'text/javascript','.mjs':'text/javascript','.css':'text/css','.woff2':'font/woff2','.ttf':'font/ttf','.png':'image/png','.svg':'image/svg+xml'}[ext]||'application/octet-stream'});response.end(bytes);
});
const port=Number(process.env.PLAUDE_QA_PORT)||4187;
server.listen(port,'127.0.0.1',()=>console.log(`Regression harness: http://127.0.0.1:${port}/surface/index.html`));
