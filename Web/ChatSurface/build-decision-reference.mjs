import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';

// Current installed Claude 3.1623.1. Only module/package services are rebound;
// dialog/field/button/approval declarations and styles remain source slices.
export function prepareDecisionReference({base,output,cache,referenceRoot,pinFrom}) {
  const pinned=path.resolve(base,'../../Resources/Reference/ClaudeDecisions');
  const assets=pinFrom || path.join(pinned,'assets/v1');
  const frame='shared-frame-Xx-llYK5.js',vendor='vendor-frame-CnSY1sxv.js',decisions='shared-37-gpsCs11L.js';
  const outputDir=path.join(cache,'decisions');fs.mkdirSync(outputDir,{recursive:true});
  const modules=new Map(),copied=new Set(),evidence=[];
  const host={
    [vendor]:{i:'reactFactory',me:'jsxRuntime',Hn:'reactDOM'},
    [decisions]:{T:'featureOff',Ae:'featureOff',de:'nativeFullscreenStore',ue:'featureOff',H:'featureOff',fe:'featureOff',oe:'registerLocalModule',t:'loadLocal',e:'loadError'},
    'vendor-intl-DYfox5Co.js':{q:'useIntl'},
    'c280f9bbb-dB5QLFrp.js':{c:'featureOff'},
    [frame]:{n:'loadLocal',t:'loadError',Jr:'noMobileSheets'},
    'cc5a62f6f-HG4ygQac.js':{ee:'workspaceFeatureOff'},
    'c227f4d5e-B8RiNIYP.js':{Da:'workspaceFeatureOff'},
    'cccc2cf0a-DICypOf4.js':{Q:'useWorkspaceSelector',Ku:'useNativePaneStore',gf:'FileSelectionContext',xf:'useFileSelected',vf:'selectFileRange',Ef:'isFileSelected',gv:'nativeFileDrag',hf:'useFileAvailability',cf:'useNativeFileMenu',kf:'useContextOpen',ff:'NativeFileMenu',yf:'NativeSelectionMenu',lp:'FileRowTooltip',Cv:'preventContextMenu',_f:'selectAllFiles',S_:'workspaceFeatureOff',w_:'scheduleNativeFocus'},
    'c21f11e6d-DNRpuJO9.js':{_C:'NativeEmptyArtwork'},
    'c4038fd41-Bzgk2cah.js':{g:'useInertTelemetry',x:'useNativeProgressAction',p:'NativeOrigin',m:'NativeAttachmentKinds',_:'useProgressTone',b:'ProgressKnob',h:'useNativeProgressEvents'}
  };
  function module(file) {
    file=file.replace(/^\.\//,'');
    if(modules.has(file))return modules.get(file);
    const source=fs.readFileSync(path.join(assets,file),'utf8'),ast=parse(source,{sourceType:'module'});
    const exports=Object.fromEntries(ast.program.body.filter(n=>n.type==='ExportNamedDeclaration').flatMap(n=>n.specifiers).map(n=>[n.exported.name,n.local.name]));
    const value={file,source,ast,exports,roots:new Set(),requested:new Set(),result:null};modules.set(file,value);return value;
  }
  const frameModule=module(frame);frameModule.roots=new Set(['Gy','YS','Ej','xn','as','io']);
  for(const key of ['wu','Ko']){frameModule.roots.add(frameModule.exports[key]);frameModule.requested.add(key);}
  frameModule.roots.add(frameModule.exports.qc);frameModule.requested.add('qc');
  const card=module('cef5c410f-hJ2-AmUA.js');card.roots.add('b');
  const actions=module(decisions);actions.roots.add('_t');
  const placement=module('cd69aaa10-Bovmf991.js');placement.roots.add('E');placement.requested.add('createPlaceCheck');
  const vend=module(vendor);vend.roots.add('Fr');
  const panel=module('cc5a62f6f-HG4ygQac.js');for(const name of ['R','I','te','T','D'])panel.roots.add(name);
  const row=module('cccc2cf0a-DICypOf4.js');for(const name of ['aT','Dw','Ow','XC'])row.roots.add(name);
  const environmentRow=module('c227f4d5e-B8RiNIYP.js');for(const name of ['Hz'])environmentRow.roots.add(name);
  const diff=module('ca7ba268c-q-Cr_P01.js');diff.roots.add('Na');
  const diffDOM=module('c64baa838-BdderUQz.js');for(const root of ['se','ae','_'])diffDOM.roots.add(root);
  const diffHighlight=module('c68fd9df8-CJ4k-Myz.js');for(const root of ['_e','h','w','O'])diffHighlight.roots.add(root);
  const patch=module('c19cfecfb-DUAekdaq.js');patch.roots.add('C');
  const diffHeader=module('c44d00c7f-BLS-2Vv6.js');diffHeader.roots.add('ha');diffHeader.roots.add('xa');
  const progress=module('c4038fd41-Bzgk2cah.js');progress.roots.add('O');
  const empty=module('c21f11e6d-DNRpuJO9.js');for(const root of ['xC','CC','DC'])empty.roots.add(root);
  const codeStatus=module('c734f318c-DL13c0N3.js');codeStatus.roots.add('It');codeStatus.requested.add('t');
  let changed=true;
  while(changed) {
    changed=false;
    for(const value of [...modules.values()]) {
      value.result=closure(value.file,[...value.roots],Object.keys(host[value.file]||{}),assets);
      // Original diff highlighter lazily loads its grammars and themes. Capture
      // those modules into the same pinned graph so offline builds are complete.
      const retainedCode=value.result.declarations.map(declaration=>declaration.code).join('\n');
      for(const match of retainedCode.matchAll(/import\(["']\.\/([^"']+)["']\)/g)) {
        const dependency=module(match[1]);
        for(const [key,local] of Object.entries(dependency.exports)) {
          if(!dependency.roots.has(local)){dependency.roots.add(local);changed=true;}
          dependency.requested.add(key);
        }
      }
      for(const imported of Object.values(value.result.imports)) {
        if(!imported.file.startsWith('./'))throw Error('Unbound original decision service: '+imported.file);
        const dependency=module(imported.file),local=dependency.exports[imported.export];
        if(!local)throw Error('Missing original export: '+imported.file+':'+imported.export);
        if(!dependency.roots.has(local)){dependency.roots.add(local);changed=true;}
        dependency.requested.add(imported.export);
      }
    }
  }
  const workspaceHostPath=JSON.stringify(path.join(base,'workspace-host.jsx'));
  const hostPath=JSON.stringify(path.join(base,'decision-host.jsx'));
  for(const value of modules.values()) {
    const bindings=host[value.file]||{},headers=[];
    const groups=new Map();
    for(const [local,imported] of Object.entries(value.result.imports)) {
      const file=imported.file.replace(/^\.\//,'');
      if(!groups.has(file))groups.set(file,[]);
      groups.get(file).push(imported.export+' as '+local);
    }
    for(const [file,specifiers]of groups)headers.push(`import {${specifiers.join(',')}} from './${file}';`);
    const usedHost=Object.entries(bindings).filter(([local])=>value.source.includes(local));
    if(usedHost.length)headers.push(`import {${usedHost.map(([local,bound])=>bound+' as '+local).join(',')}} from ${[panel,row,environmentRow,progress,empty].includes(value)?workspaceHostPath:hostPath};`);
    const initializers=value.file===vendor?value.ast.program.body.filter(n=>n.type==='ExpressionStatement'&&n.expression.type==='CallExpression'&&n.expression.callee.name==='Fr'):value===diffDOM?value.ast.program.body.filter(node=>node.type==='IfStatement'&&value.source.slice(node.start,node.end).includes('customElements.define')):value===diffHighlight?value.ast.program.body.filter(node=>node.type==='ForOfStatement'||node.type==='ExpressionStatement'):[];
    const spans=[...value.result.declarations,...initializers.map(n=>({name:'initializer',start:n.start,end:n.end,code:value.source.slice(n.start,n.end)}))].sort((a,b)=>a.start-b.start);
    const exported=[...value.requested].map(key=>value.exports[key]+' as '+key);
    if(value.file===frame)exported.push('Gy as ConfirmationDialog','YS as TextInput','Ej as Field','xn as LabelsContext','as as Icon','io as Provider');
    if(value===card)exported.push('b as ApprovalCard');
    if(value===panel)exported.push('R as PanelSection','I as PanelStack','te as PanelHosted','T as PanelStyle','D as panelChrome');
    if(value===row)exported.push('aT as FileTreeRow','Dw as focusFileTree','Ow as navigateFileTree','XC as rankFileResults');
    if(value===environmentRow)exported.push('Hz as EnvironmentRow');
    if(value===diff)exported.push('Na as FileDiff');
    if(value===patch)exported.push('C as parsePatch');
    if(value===diffHeader)exported.push('ha as DiffFileHeader','xa as diffHeaderButtonClass');
    if(value===progress)exported.push('O as ProgressList');
    if(value===empty)exported.push('xC as EmptyProgress','CC as EmptyOutputs','DC as EmptyContext');
    if(value===actions)exported.push('_t as ApprovalDecisions');
    const code=headers.join('\n')+'\n'+spans.map(d=>value===empty?d.code.replaceAll('/images/illustrations/','plaude-chat://reference/decisions/'):d.code).join('\n')+'\nexport {'+exported.join(',')+'};\n';
    fs.writeFileSync(path.join(outputDir,value.file),code.replaceAll('import("./cf2613ee5-Btwr9m9F.js")','import("plaude-chat://reference/assets/v1/cf2613ee5-Btwr9m9F.js")'));
    evidence.push({file:value.file,sha256:crypto.createHash('sha256').update(value.source).digest('hex'),roots:[...value.roots],hostBindings:bindings,spans:spans.map(({name,start,end})=>({name,start,end}))});
    copied.add(value.file);
  }
  const css='c6a992d55-Bt_TAkxU.css',text=fs.readFileSync(path.join(assets,css),'utf8');copied.add(css);
  for(const match of text.matchAll(/url\((?:["'])?\/assets\/v1\/([^)'"\s]+)/g))copied.add(match[1]);

  for(const kind of ['progress','artifacts','context'])for(const tone of ['','-dark'])copied.add(`session-${kind}${tone}.svg`);
  if(pinFrom) {
    fs.mkdirSync(path.join(pinned,'assets/v1'),{recursive:true});
    for(const file of copied)fs.copyFileSync(path.join(assets,file),path.join(pinned,'assets/v1',file));
    fs.writeFileSync(path.join(pinned,'SOURCE.json'),JSON.stringify({installedVersion:'3.1623.1',source:'Claude.app/Contents/Resources/ion-dist/assets/v1',files:[...copied].map(file=>({file,sha256:crypto.createHash('sha256').update(fs.readFileSync(path.join(assets,file))).digest('hex')}))},null,2)+'\n');
  }
  const illustrations=Object.fromEntries([...copied].filter(file=>file.startsWith('session-')&&file.endsWith('.svg')).map(file=>[file,fs.readFileSync(path.join(pinned,'assets/v1',file),'utf8')]));
  const illustrationModule=path.join(outputDir,'illustrations.js');fs.writeFileSync(illustrationModule,'export default '+JSON.stringify(illustrations)+';\n');
  const provenance=JSON.parse(fs.readFileSync(path.join(pinned,'SOURCE.json'),'utf8'));
  for(const entry of provenance.files)if(crypto.createHash('sha256').update(fs.readFileSync(path.join(pinned,'assets/v1',entry.file))).digest('hex')!==entry.sha256)throw Error('Decision source mismatch: '+entry.file);
  // Keep the CSS byte-for-byte apart from local font URLs.
  const destination=path.join(referenceRoot,'decisions');fs.mkdirSync(destination,{recursive:true});
  for(const file of copied) {
    if(file.endsWith('.js'))continue;
    const bytes=fs.readFileSync(path.join(pinned,'assets/v1',file));
    fs.writeFileSync(path.join(destination,file),file===css?bytes.toString().replaceAll('/assets/v1/','plaude-chat://reference/decisions/'):bytes);
  }
  fs.writeFileSync(path.join(output,'decision-source-ranges.json'),JSON.stringify({installedVersion:provenance.installedVersion,modules:evidence},null,2));
  return {'@workspace/illustrations':illustrationModule,'@decision/ui':path.join(outputDir,frame),'@decision/card':path.join(outputDir,card.file),'@decision/actions':path.join(outputDir,actions.file),'@reference/code-status':path.join(outputDir,codeStatus.file),'@workspace/panel':path.join(outputDir,panel.file),'@workspace/row':path.join(outputDir,row.file),'@workspace/environment-row':path.join(outputDir,environmentRow.file),'@workspace/progress':path.join(outputDir,progress.file),'@workspace/empty':path.join(outputDir,empty.file),'@workspace/diff':path.join(outputDir,diff.file),'@workspace/patch':path.join(outputDir,patch.file),'@workspace/diff-header':path.join(outputDir,diffHeader.file)};
}
