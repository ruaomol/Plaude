import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import traverseModule from '../Web/ChatSurface/node_modules/@babel/traverse/lib/index.js';
const traverse=traverseModule.default||traverseModule;
const defaultRoot=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../Resources/Reference/ClaudeUI/assets/v1');
const parsedModules=new Map();
export function clearClosureCache(){parsedModules.clear();}
export function closure(file,roots,externals=[],root=defaultRoot,cacheAST=false){
 root=root.replace(/\/?$/,'/');
 const filename=root+file,stat=fs.statSync(filename),stamp=stat.mtimeMs+':'+stat.size;
 let cached=cacheAST?parsedModules.get(filename):undefined;
 if(!cached||cached.stamp!==stamp){
  const source=fs.readFileSync(filename,'utf8'),ast=parse(source,{sourceType:'module'});let program;
  traverse(ast,{Program(p){program=p;p.stop();}});
  cached={source,program,stamp};if(cacheAST)parsedModules.set(filename,cached);
 }
 const {source,program}=cached;
 const selected=new Map(),imports=new Map(),external=new Set(externals),unknown=new Set();
 function add(name){
  if(selected.has(name)||imports.has(name)||external.has(name))return;
  const b=program.scope.getBinding(name);if(!b){unknown.add(name);return;}
  if(b.path.isImportSpecifier()||b.path.isImportDefaultSpecifier()||b.path.isImportNamespaceSpecifier()){
   imports.set(name,{file:b.path.parent.source.value,export:b.path.node.imported?.name||'default'});return;
  }
  const p=b.path;selected.set(name,p);
  const reference=q=>{const v=q.scope.getBinding(q.node.name);if(v?.scope===program.scope)add(q.node.name);else if(!v)unknown.add(q.node.name);};
  p.traverse({ReferencedIdentifier:reference,
   AssignmentExpression(q){const left=q.get('left');if(left.isIdentifier())reference(left);},
   UpdateExpression(q){const value=q.get('argument');if(value.isIdentifier())reference(value);}
  });
 }
 roots.forEach(add);
 const declarations=[...selected.values()].sort((a,b)=>a.node.start-b.node.start).map(p=>({name:p.node.id?.name,kind:p.isVariableDeclarator()?p.parent.kind:null,start:p.node.start,end:p.node.end,code:(p.isVariableDeclarator()?p.parent.kind+' ':'')+source.slice(p.node.start,p.node.end)+';'}));
 return {file,roots,source,declarations,imports:Object.fromEntries(imports),globals:[...unknown]};
}
if(process.argv[2]){const r=closure(process.argv[2],process.argv.slice(3));console.log(JSON.stringify({...r,source:undefined,declarations:r.declarations.map(x=>({name:x.name,chars:x.code.length}))},null,2));}
