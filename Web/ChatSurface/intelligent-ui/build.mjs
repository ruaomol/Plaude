import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {parse} from '@babel/parser';
const base=path.dirname(fileURLToPath(import.meta.url)),vendor=path.join(base,'vendor');
export function verifyIntelligentSource(){
  const lock=JSON.parse(fs.readFileSync(path.join(vendor,'UPSTREAM.json'),'utf8'));
  for(const [file,hash] of Object.entries(lock.files))if(crypto.createHash('sha256').update(fs.readFileSync(path.join(vendor,file))).digest('hex')!==hash)throw Error('Open Intelligent UI source changed: '+file);
  return lock;
}
export const intelligentPlugin={name:'plaude-intelligent-ui',setup(build){
  build.onResolve({filter:/\?raw$/},args=>({path:path.resolve(args.resolveDir,args.path.slice(0,-4)),namespace:'intelligent-css'}));
  build.onLoad({filter:/.*/,namespace:'intelligent-css'},args=>({contents:fs.readFileSync(args.path,'utf8'),loader:'text'}));
  build.onResolve({filter:/^\.\/glyph$/},args=>args.importer.startsWith(vendor)?{path:path.join(base,'glyph.jsx')}:undefined);
  build.onResolve({filter:/^lucide-react$/},args=>args.importer.startsWith(vendor)?{path:path.join(base,'lucide-compat.jsx')}:undefined);
  build.onLoad({filter:/vendor\/components\/(controls|extra)\.tsx$/},args=>{
    const source=fs.readFileSync(args.path,'utf8'),tree=parse(source,{sourceType:'module',plugins:['typescript','jsx']}),edits=[];
    const labels={Previous:'上一页',Next:'下一页','Tap to flip':'点击翻面',Value:'数值',Date:'日期',Timer:'计时器',Pause:'暂停',Start:'开始',Resume:'继续',Reset:'重置','Choose…':'请选择','Copy code':'复制代码',Copied:'已复制',Copy:'复制'};
    function visit(node,parent){
      if(!node||typeof node!=='object')return;
      const label=node.type==='JSXText'?labels[node.value.trim()]:node.type==='StringLiteral'?labels[node.value]:undefined;
      if(label&&(node.type==='JSXText'||['JSXAttribute','LogicalExpression','ConditionalExpression'].includes(parent?.type))){
        let code='plaudeUI('+JSON.stringify(label)+')';if(node.type==='JSXText'||parent?.type==='JSXAttribute')code='{'+code+'}';edits.push({start:node.start,end:node.end,code});return;
      }
      for(const value of Object.values(node))if(Array.isArray(value))value.forEach(x=>visit(x,node));else if(value&&typeof value==='object'&&value.type)visit(value,node);
    }
    visit(tree,null);let adapted=source;for(const edit of edits.sort((a,b)=>b.start-a.start))adapted=adapted.slice(0,edit.start)+edit.code+adapted.slice(edit.end);
    return {contents:'import {ui as plaudeUI} from '+JSON.stringify(path.resolve(base,'../localization.mjs'))+';\n'+adapted,loader:'tsx',resolveDir:path.dirname(args.path)};
  });
  // Extra widgets supply schemas for native Code/Math adapters. Their KaTeX
  // stylesheet must never become a second global stylesheet in the chat.
  build.onResolve({filter:/^katex\/dist\/katex\.min\.css$/},()=>({path:'native-math',namespace:'intelligent-empty'}));
  build.onLoad({filter:/.*/,namespace:'intelligent-empty'},()=>({contents:'',loader:'js'}));
}};
