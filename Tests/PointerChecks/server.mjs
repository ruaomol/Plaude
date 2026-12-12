// Test-only loopback transport for the exact production bundles. The native
// app still uses its locked custom scheme and original CSP unchanged.
import http from 'node:http';import fs from 'node:fs';import path from 'node:path';
const root=path.resolve(new URL('../..',import.meta.url).pathname),port=39423;
const sample=JSON.parse(fs.readFileSync(path.join(root,'Tests/Fixtures/pointer-reference.json')));
const sidebar={locale:'zh-CN',mode:'chat',page:'conversation',selectedID:'first',accountName:'本地工作区',connected:true,settings:{type:'all',status:'active',group:'none',sort:'recency'},sessions:[{id:'first',title:'鼠标交互检查',updatedAt:Date.now(),createdAt:Date.now()},{id:'second',title:'悬停显示操作',updatedAt:Date.now(),createdAt:Date.now()}]};
function bootstrap(kind){return `<script>window.qaActions=[];window.qaSnapshot=${JSON.stringify(kind==='chat'?sample:sidebar)};window.webkit={messageHandlers:{${kind}:{postMessage:m=>{window.qaActions.push(m);if(m.action==='ready')window.${kind==='chat'?'claudexUpdate':'claudexSidebarUpdate'}(${JSON.stringify(kind==='chat'?sample:sidebar)});parent.postMessage({kind:'${kind}',message:m},location.origin)}}}};</script>`;}
const server=http.createServer((req,res)=>{
 const url=new URL(req.url,'http://127.0.0.1:'+port);
 if(url.pathname==='/'){res.setHeader('content-type','text/html');res.end(fs.readFileSync(path.join(root,'Tests/PointerChecks/shell.html')));return;}
 let base=url.pathname.startsWith('/surface/')?'ChatSurface':url.pathname.startsWith('/reference/')?'ChatReference':null;if(!base){res.writeHead(404);res.end();return;}
 const file=path.resolve(root,'.build',base,url.pathname.replace(/^\/(surface|reference)\//,''));
 if(!file.startsWith(path.join(root,'.build',base)+'/')){res.writeHead(403);res.end();return;}
 try{let content=fs.readFileSync(file),ext=path.extname(file),mime={'.html':'text/html','.js':'text/javascript','.mjs':'text/javascript','.css':'text/css','.woff2':'font/woff2','.woff':'font/woff','.svg':'image/svg+xml','.png':'image/png'}[ext]||'application/octet-stream';
 if(['.html','.js','.mjs','.css'].includes(ext)){content=content.toString().replaceAll('claudex-chat://reference/','/reference/').replaceAll('claudex-chat://surface/','/surface/');if(ext==='.html'){content=content.replace(/<meta http-equiv="Content-Security-Policy"[^>]+>/,'');const kind=file.endsWith('sidebar.html')?'sidebar':'chat';let boot=bootstrap(kind);if(url.searchParams.has('portal')){boot=boot.replace(JSON.stringify(sidebar),JSON.stringify({scene:'popup',locale:'zh-CN'})).replace(JSON.stringify(sidebar),JSON.stringify({scene:'popup',locale:'zh-CN'}));}if(url.searchParams.has('popup')){const snapshot={...sidebar,scene:'popup',popupID:'qa-popup',popup:url.searchParams.get('popup'),anchor:JSON.parse(url.searchParams.get('anchor'))};boot=boot.replace(JSON.stringify(sidebar),JSON.stringify(snapshot));}content=content.replace('<head>','<head>'+boot);}}
 res.writeHead(200,{'content-type':mime,'cache-control':'no-store'});res.end(content);
 }catch{res.writeHead(404);res.end();}
});server.listen(port,'127.0.0.1',()=>console.log('Pointer QA: http://127.0.0.1:'+port));
