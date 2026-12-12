import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {parse} from '@babel/parser';
import {build} from 'esbuild';

// The original child extension runs inside Pi Durable. Isolate the pure
// schedule functions from the gateway and its network transports.
export async function buildPots({base}){
  const root=path.resolve(base,'../../Resources/Reference/Pots');
  const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
  const files=new Map();
  for(const [file,{sha256,blob}] of Object.entries(manifest.files)){
    const bytes=fs.readFileSync(path.join(root,file));
    if(createHash('sha256').update(bytes).digest('hex')!==sha256||
       createHash('sha1').update('blob '+bytes.length+'\0').update(bytes).digest('hex')!==blob)
      throw new Error('Pots source mismatch '+file);
    files.set(file,bytes.toString());
  }
  if(files.get('LICENSE')!==fs.readFileSync(path.join(root,'../../ThirdPartyNotices/pi-durable-bot-LICENSE.txt'),'utf8'))
    throw new Error('Missing Pots license');
  function bind(file,names){
    const code=files.get(file);
    const nodes=parse(code,{sourceType:'module',plugins:['typescript']}).program.body;
    const pending=new Set(names.split(' ')), parts=[];
    for(const node of nodes){
      const item=node.declaration??node;
      const name=item.id?.name??item.declarations?.[0]?.id?.name;
      if(pending.delete(name))parts.push(code.slice(item.start,item.end));
    }
    if(pending.size)throw new Error('Unbound Pots declarations '+[...pending]);
    return parts.join('\n');
  }
  const runtime=path.resolve(base,'../../Runtime/Pots');
  const routines="import {Cron,Result} from 'effect';\n"+
    bind('src/gateway/routines.ts','localZone nextAfter routineProblem')+'\nexport {nextAfter,routineProblem};';
  const destination=path.resolve(base,'../../.build/Pots');
  const result=await build({
    entryPoints:[path.join(runtime,'worker.mjs')],platform:'node',bundle:true,format:'esm',target:'node22',
    banner:{js:"import {createRequire as nodeRequire} from 'node:module';const require=nodeRequire(import.meta.url);"},
    nodePaths:[path.join(runtime,'node_modules')],metafile:true,legalComments:'eof',
    plugins:[{name:'pots-routines',setup(builder){
      builder.onResolve({filter:/^pots:routines$/},()=>({path:'routines.ts',namespace:'pots'}));
      builder.onLoad({filter:/.*/,namespace:'pots'},()=>({contents:routines,loader:'ts',resolveDir:runtime}));
    }}],
    outfile:path.join(destination,'worker.mjs')
  });
  const notices=new Set();
  for(const file of Object.keys(result.metafile.inputs)){
    if(!file.includes('node_modules/'))continue;
    const parts=file.split('node_modules/').pop().split('/');
    const name=parts.slice(0,parts[0].startsWith('@')?2:1).join('/');
    const directory=path.join(runtime,'node_modules',name);
    const license=fs.readdirSync(directory).find(item=>/^licen[sc]e(\.(md|txt))?$/i.test(item));
    if(license)notices.add(name+'\n'+fs.readFileSync(path.join(directory,license),'utf8'));
    else if(name.startsWith('@earendil-works/'))notices.add(name+'\n'+fs.readFileSync(path.join(runtime,'pi-LICENSE'),'utf8'));
    else throw new Error('Missing packaged license '+name);
  }
  fs.writeFileSync(path.join(destination,'NOTICES.txt'),[...notices].join('\n\n'));
}
// Keep the pinned Working implementation unchanged, including its timers.
export const potsBrowser={name:'pots-working',setup(plugin){
  plugin.onLoad({filter:/\/Pots\/src\/gateway\/working\.ts$/},({path:file})=>({
    loader:'ts',contents:[
      'const wrap=fn=>(...args)=>({id:fn(...args),unref(){}});',
      'const setInterval=wrap(window.setInterval.bind(window)),setTimeout=wrap(window.setTimeout.bind(window));',
      'const clearInterval=t=>window.clearInterval(t?.id),clearTimeout=t=>window.clearTimeout(t?.id);',
      fs.readFileSync(file,'utf8')
    ].join('\n')
  }));
}};
