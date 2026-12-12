import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';

// The Code surface has its own Alluvium parser and CDS Prose renderer. The
// conversation renderer is a different product surface and cannot stand in for it.
export function prepareCodeReference({base,cache,evidence,capture=false}) {
  const version='3.1623.1';
  const frozen=path.resolve(base,'../../Resources/Reference/ClaudeCodeRenderer',version);
  const installed=process.env.CLAUDE_ASSETS;
  const root=capture?installed:frozen,modules=new Map(),exportsCache=new Map();
  const destination=path.join(cache,'code');fs.mkdirSync(destination,{recursive:true});
  const host=JSON.stringify(path.join(base,'code-renderer-host.jsx'));
  const react={_o:'useId',Ba:'cx',Co:'useRef',Ha:'jsx',Ua:'jsxs',Va:'Fragment',Ya:'Fragment',fo:'useContext',to:'createContext',wo:'useState',so:'memo',bo:'useLayoutEffect',ho:'useEffect',uo:'use',no:'createElement',io:'forwardRef',yo:'useEffectEvent',lo:'flushSync',To:'useSyncExternalStore'};
  const services={
    'preload-helper-D0dM6GpB.js':{n:'annotateError',t:'loadModule'},
    'shared-104-BCGAQIp5.js':{Tp:'identity',zp:'identity',Hp:'identity',Bp:'identity'},
    'shared-0-BRYCPbU4.js':{sb:'runGuarded',Ou:'rtlPattern'},
    'shared-5-MQeXbHlI.js':{Mn:'direction'},
    'shared-78-B8fHKiM1.js':{is:'hasRTL'},
    'shared-25-D8oBlgfe.js':{Rh:'codeFeature'},
    'shared-4-CvwcOITp.js':{_t:'paceContext'},
    'cbb72cde9-Bca581Hn.js':{Q:'ImageBoundary',U:'linkShape'},
    'c476e9be4-CMMxhi_4.js':{n:'identity'},
    'c7b19a753-BjS8SZYc.js':{n:'inlineDecorator'},
  };
  const boundaries={
    'c19e90103-DFrV3dpl.js':{
      // Native services and existing syntax/math engines share the host's React.
      // Parsing, block/inline nodes, commit/frontier logic, fade ledger, tables,
      // list nesting, heading offsets and CDS Prose remain shipped declarations.
      Sg:'CodeImage',vg:'CodeLink',Kh:'CodeInline',Ls:'CodeMention',s_:'noTelemetry',
      V_:'CodeFallback',Bi:'identityFactory',Ha:'featureOff',Do:'identity',ke:'onceFactory',
      Vc:'featureOn',ho:'noLinkifier',Oi:'featureOff',zh:'CodeCheckbox',
      Of:'CodeFence',pd:'CodeDiagram',Ag:'CodeMath',xd:'CodeSearchTree',
      at:'CodeErrorBoundary',ft:'identityFactory',Ug:'CodeIssue',Wl:'noMentionRules',Jl:'noCutRule',
      Hf:'CodeExpandedTable',Wi:'noop',Wn:'noop',
    },
  };
  const exportsOf=file=>{
    if(!exportsCache.has(file)){
      const ast=parse(fs.readFileSync(path.join(root,file),'utf8'),{sourceType:'module'});
      exportsCache.set(file,Object.fromEntries(ast.program.body.filter(n=>n.type==='ExportNamedDeclaration').flatMap(n=>n.specifiers).map(n=>[n.exported.name,n.local.name])));
    }
    return exportsCache.get(file);
  };
  const frame='shared-frame-Xx-llYK5.js',vendor='vendor-frame-CnSY1sxv.js';
  function sourceClosure(file,names){
    const raw=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(raw,{sourceType:'module'});
    const topNames=ast.program.body.flatMap(node=>node.type==='VariableDeclaration'?node.declarations.map(d=>d.id?.name):node.type==='FunctionDeclaration'?[node.id.name]:node.type==='ImportDeclaration'?node.specifiers.map(s=>s.local.name):[]).filter(Boolean);
    const loops=ast.program.body.filter(node=>['ForStatement','ForOfStatement','ForInStatement'].includes(node.type));
    const roots=new Set(names),chosen=new Set();let result;
    for(let changed=true;changed;){
      result=closure(file,[...roots],Object.keys(boundaries[file]||{}),root);changed=false;
      const selected=new Set(result.declarations.map(d=>d.name));
      for(const node of loops){
        const code=raw.slice(node.start,node.end),mentions=name=>new RegExp('(?<![\\w$])'+name.replaceAll('$','\\$')+'(?![\\w$])').test(code);
        if(chosen.has(node)||![...selected].some(mentions))continue;
        chosen.add(node);for(const name of topNames)if(mentions(name))roots.add(name);changed=true;
      }
    }
    result.initializers=[...chosen].map(node=>({start:node.start,end:node.end,code:raw.slice(node.start,node.end)}));
    return result;
  }
  function resolve(file,key){
    if(file===vendor){if(!react[key])throw Error('Code React binding: '+key);return {host:react[key]};}
    if(file===frame){
      const local=exportsOf(file)[key];
      if(/^[IJKZ][0-9]$/.test(local))return {file:'compiler-cache.mjs',export:local};
      const binding={Ld:'useReducedMotion',Sd:'codeSize',Lf:'cx'}[key];
      if(binding)return {host:binding};
      throw Error('Unbound Code frame service: '+key+' ('+local+')');
    }
    const service=services[file]?.[key];if(service)return {host:service};
    if(!/^(c19e90103|c7b19a753|c1ff81dfc|ce044ea01|cae93ec19|c2d03a751|c89efce1a|c851b27a8|cd535dee8|cd902d735|shared-10|shared-styles-|vendor-markdown-|rolldown-runtime-)/.test(file))throw Error('Unbound Code module: '+file+':'+key);
    const mod=modules.get(file)||{file,keys:new Set()};modules.set(file,mod);mod.keys.add(key);
    return {file,export:key};
  }
  resolve('c19e90103-DFrV3dpl.js','t');
  resolve('c19e90103-DFrV3dpl.js','X');
  let changed=true;
  while(changed){
    const before=[...modules.values()].map(m=>m.file+':'+[...m.keys].join()).join('|');
    for(const mod of [...modules.values()]){
      const names=[...mod.keys].map(key=>{const name=exportsOf(mod.file)[key];if(!name)throw Error('Code export missing: '+mod.file+':'+key);return name;});
      mod.result=sourceClosure(mod.file,names);
      mod.bindings=Object.fromEntries(Object.entries(mod.result.imports).map(([binding,dep])=>[binding,resolve(dep.file.slice(2),dep.export)]));
    }
    changed=before!==[...modules.values()].map(m=>m.file+':'+[...m.keys].join()).join('|');
  }
  const compilerNames=new Set(['J9']);
  for(const mod of modules.values())for(const dep of Object.values(mod.bindings))if(dep.file==='compiler-cache.mjs')compilerNames.add(dep.export);
  const compiler=closure(frame,[...compilerNames],['J9'],root);
  const compilerCode="import {c as J9} from 'react/compiler-runtime';\n"+compiler.declarations.map(d=>d.code).join('\n')+'\nexport {'+[...compilerNames].join(',')+'};';
  fs.writeFileSync(path.join(destination,'compiler-cache.mjs'),compilerCode);
  const digest=file=>crypto.createHash('sha256').update(fs.readFileSync(path.join(root,file))).digest('hex');
  const ledger=[];
  for(const mod of modules.values()){
    const headers=[];
    for(const [binding,dep]of Object.entries(mod.bindings))headers.push(dep.host?`import {${dep.host} as ${binding}} from ${host};`:`import {${dep.export} as ${binding}} from './${dep.file}';`);
    const locals=boundaries[mod.file]||{};
    if(Object.keys(locals).length)headers.push(`import {${Object.entries(locals).map(([binding,key])=>key+' as '+binding).join(',')}} from ${host};`);
    const footer=[...mod.keys].map(key=>`${exportsOf(mod.file)[key]} as ${key}`).join(',');
    fs.writeFileSync(path.join(destination,mod.file),headers.join('\n')+'\n'+[...mod.result.declarations,...mod.result.initializers].sort((a,b)=>a.start-b.start).map(d=>d.code).join('\n')+'\nexport {'+footer+'};');
    ledger.push({file:mod.file,sha256:digest(mod.file),exports:[...mod.keys],ranges:mod.result.declarations.map(({name,start,end})=>({name,start,end})),initializers:mod.result.initializers.map(({start,end})=>({start,end})),hostBindings:locals});
  }
  const cssFile='c6a992d55-Bt_TAkxU.css',css=fs.readFileSync(path.join(root,cssFile),'utf8');
  // Keep the matching utility rules too: table column minima, disclosures and
  // code cells can use classes that do not exist in Cowork's older CDS build.
  fs.writeFileSync(path.join(cache,'assets/v1/code-prose.css'),'@scope (.code-prose-host, .code-tool-surface) {\n'+css.replace(/@font-face\{[^}]*\}/g,'')+'\n}\n'+fs.readFileSync(path.join(root,'c19e90103-CuNz46ca.css'),'utf8'));
  const sources=[...modules.keys(),frame,cssFile,'c19e90103-CuNz46ca.css'];
  if(capture){
    fs.mkdirSync(frozen,{recursive:true});for(const file of sources)fs.copyFileSync(path.join(root,file),path.join(frozen,file));
    fs.writeFileSync(path.join(frozen,'source-lock.json'),JSON.stringify({version,sources:sources.map(file=>({file,sha256:digest(file)}))},null,2));
  }else{
    const lock=JSON.parse(fs.readFileSync(path.join(frozen,'source-lock.json'),'utf8'));
    for(const entry of lock.sources)if(digest(entry.file)!==entry.sha256)throw Error('Code source hash mismatch: '+entry.file);
  }
  evidence.push({feature:'Code Alluvium renderer',version,modules:ledger});
  fs.mkdirSync(path.resolve(base,'../../Artifacts/rea/code-parity-20261023'),{recursive:true});
  fs.writeFileSync(path.resolve(base,'../../Artifacts/rea/code-parity-20261023/source-ranges.json'),JSON.stringify({version,modules:ledger,compiler:compiler.declarations.map(({name,start,end})=>({name,start,end})),css:{file:cssFile,sha256:digest(cssFile),scope:'.code-prose-host, .code-tool-surface'}},null,2));
  return {'@reference/code-prose':path.join(destination,'c19e90103-DFrV3dpl.js')};
}
