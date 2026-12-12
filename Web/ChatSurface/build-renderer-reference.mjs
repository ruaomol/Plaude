import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';
import {prepareSidebarReference} from './build-sidebar-reference.mjs';
import {prepareToolCodeReference} from './build-tool-code-reference.mjs';

// Source slices, not rewritten renderers. Only desktop services are rebound.
// Imports are resolved explicitly; an unknown app dependency fails the build.
export function prepareRendererReference({assets,cache,base,retain,evidence}) {
  const frame='shared-frame-BfjMqbuN.js',vendor='vendor-frame-DfPJ1QmD.js';
  const exportCache=new Map();
  const exportsOf=file=>{if(!exportCache.has(file))exportCache.set(file,Object.fromEntries(parse(fs.readFileSync(path.join(assets,file),'utf8'),{sourceType:'module'}).program.body.filter(n=>n.type==='ExportNamedDeclaration').flatMap(n=>n.specifiers).map(n=>[n.exported.name,n.local.name])));return exportCache.get(file);};
  const local=(file,key)=>{const name=exportsOf(file)[key];if(!name)throw Error(`Missing export ${file}:${key}`);return name;};
  const modules=[];
  const add=(name,file,roots,host={})=>{const result=closure(file,roots,Object.keys(host),assets);modules.push({name,file,roots,host,result});return modules.at(-1);};
  const host=JSON.stringify(path.join(base,'renderer-host.jsx'));
  const source=(name,file,keys)=>add(name,file,keys.map(key=>local(file,key)));
  const coreFile='shared-10-BduvWhe8.js';
  const core=add('renderer-core',coreFile,['s_','Kv','xb','Qv','qv','Jv','qg','Kg','Tf','um','Bu','Uu','Eo',...['An','jn','Sn','zn','Rn','Vn'].map(key=>local(coreFile,key))],{
    uf:'noop',nt:'noop',rt:'subscribeNoop',st:'noop',tt:'StreamMetricsContext',
    _e:'useStableCallback',P:'featureOff',Xt:'useIntl',te:'featureParameter',z:'noop',
    be:'useNativeClipboard',O:'runTask',Pe:'unicodeRegex',Hl:'noop',Al:'noop',tu:'noop',
    Cu:'inPageHighlightEngine',Rv:'UnsupportedMermaid',Ft:'useColorMode',
    qe:'safeHref',Je:'identity'
  });
  const prose=add('renderer-prose','c89efce1a-Dx_6wz2f.js',['dc','fc','hc','gc','_c','mc','Nc','Pc','Ic','Lc','Rc','Mc','bc','yc','oc','Us','Kc','Jt','Xt','Zt','Yt','qt'],{
    hs:'TableText',_e:'artifactTriggerStore',T:'noop'
  });
  const timeline=add('renderer-timeline','cc1aae219-Bd1YvDXP.js',['MW','YH','JH','GH','OW','zU'],{
    Q:'useIntl',Z:'IntlMessage',an:'useMotionPreference',Fc:'TimelineSpark',Vm:'featureOff',Fx:'featureOff',Px:'featureOff',
    ke:'featureOff',ae:'resizeObserverFor',rh:'unusedClass',Hm:'unusedStyle'
  });
  const thoughtSummary=add('renderer-thought-summary','c05b96c7f-DdfnpDBP.js',['Th']);
  const toolSummary=source('renderer-tool-summary','shared-130-Bwsvvi4y.js',['Nr']);
  const layout=add('renderer-layout','shared-3-BRUZTCoh.js',['xm','pO','am'],{$u:'runTask'});
  const utils=source('renderer-utils','shared-0-ByI5P0CP.js',['wp','Py','Qb','$b','vv','ou','nu','Xl']);
  const tree=source('renderer-tree','shared-4-DZQ4lVmS.js',['Gn','Wn']);
  const append=source('renderer-append','shared-52-DGMy0WSK.js',['D']);
  const direction=source('renderer-direction','shared-5-BcqPJtUL.js',['E','fr','Qn','Zn','or','rr']);
  const math=add('renderer-math','c851b27a8-CVHvij9b.js',['Ve','m']);
  const deleteDialog=add('renderer-delete','shared-16-c-X23N9F.js',['Ld'],{J:'useIntl',br:'identity',fd:'unusedDeletionSuffix'});
  const card=add('renderer-approval-card','cef5c410f-CRVqYSse.js',['b']);
  const decisions=add('renderer-decisions',coreFile,['eS'],{ax:'featureOff',Fx:'useNativeApprovalPlace',pt:'nativeFullscreenStore',ut:'featureOff',dt:'featureOff',ct:'featureOff'});
  const approvalAttrs=source('renderer-approval-attributes','shared-156-Ru-YXu9U.js',['zn','Ln']);
  const approvalWindow=source('renderer-approval-window','shared-25-BYAUD-Ab.js',['au','Ff']);
  const messages=add('renderer-message-list','c6eb5f8cf-CF5AG64w.js',['pn'],{We:'TranscriptRow',Ut:'NoToolIsolation'});
  const keys=source('renderer-message-keys','shared-130-Bwsvvi4y.js',['_b']);
  const artifactTypes=source('renderer-artifact-types','shared-104-A_oIUFQK.js',['Dn','Vn','ir']);
  const fileGlyphs=source('renderer-file-glyphs','shared-2-BoUuApp2.js',['Rt','Lt']);
  const shortcuts=add('renderer-shortcuts','c518a31cc-Ce1sHYjx.js',['Y','Z','be'],{f:'nativeShortcutBindings',p:'identity',xe:'NativeShortcutBody',Te:'NativeShortcutBody'});
  const shortcutModal=add('renderer-shortcut-modal','shared-104-A_oIUFQK.js',['jz']);
  const languageLayout=source('renderer-language-layout','shared-19-DQ7bbG4j.js',['Ci','vi','wi','xi','yi','bi']);
  const language=add('renderer-language','c49da61a8-BxidsGby.js',['z']);
  const question=add('renderer-question','c05b96c7f-DdfnpDBP.js',['Qc'],{pn:'NativeQuestionPreview',En:'NativeQuestionPreviewDialog'});
  const questionHook=add('renderer-question-hook','c8cf7b513-CrHKtiSw.js',['p']);
  const questionDraft=source('renderer-question-draft','c8367fa19-o9PPSmpu.js',['i','n','r','t']);
  const questionStyles=source('renderer-question-style','shared-9-Co0ph6Xn.js',['k','t','s','Z','Q','$','nt','Y','rt','tt','it','K']);
  const selection=source('renderer-selection','shared-25-BYAUD-Ab.js',['Sn']);
  const questionText=source('renderer-question-text','shared-2-BoUuApp2.js',['sd']);
  const status=add('renderer-status','ca2ef848d-CKbIdz6g.js',['_J'],{dp:'useIntl',wo:'featureOff',KA:'NativeStatusSpark',gJ:'NoToolIsolation'});
  const statusMark=add('renderer-status-mark','c05970c42-nkZr91_D.js',['Q'],{f:'featureOff',p:'featureOff',g:'noop',_:'NoToolIsolation',u:'runTask'});
  const markSchedule=source('renderer-mark-schedule','shared-25-BYAUD-Ab.js',['Qm']);
  const statusClock=source('renderer-status-clock','c93058e68-BZctuFpI.js',['t']);
  const statusRow=add('renderer-status-row','c734f318c-BSUCqMkp.js',['jt'],{h:'NoToolIsolation'});
  const messageWrapper=add('renderer-message-wrapper','c80ec48f8-f8U3aVhb.js',['Ve','Dr','Er'],{P:'NoToolIsolation'});
  const messageUtils=source('renderer-message-utils','shared-2-BoUuApp2.js',['X','Z']);
  const messageStyle=source('renderer-message-style','c8ba53634-Qe339QHm.js',['r','i']);
  const panel=add('renderer-task-panel','cc5a62f6f-CuKrQeqS.js',['R','I','v','S','y','C','D'],{l:'featureOff'});
  const fileRow=add('renderer-task-file','c21f11e6d-BWlJgL2n.js',['Sv'],{La:'nativeWorkingDocumentTitle'});
  const fileNames=source('renderer-file-names','c2105d154-DRtdl_um.js',['o','u','i','a']);
  const filePath=source('renderer-file-path','shared-6-DkPBS4Mh.js',['Va','nc']);
  const fileTitle=source('renderer-file-title','ca2ef848d-CKbIdz6g.js',['C']);
  const fileIcon=source('renderer-file-icon','c1373296b-CI7kP3LY.js',['n']);
  const titleParts=source('renderer-title-parts','shared-130-Bwsvvi4y.js',['so','ja','Ya','Ka','no','ao','oo','_b']);
  const titleString=source('renderer-title-string','shared-78-BDwyc9QD.js',['Tb']);
  const tooltipSide=source('renderer-tooltip-side','shared-28-DpnCXf6C.js',['bo']);
  const frameKeys=new Set(['oi','qs','xd','rd','tu','Zi','Qi','ho','ui','$l']); // Original controls, inputs, checkbox, portal container, density and locale context.
  const vendorKeys=new Set(['Ga']); // Original React Activity used by the frame/sidebar.
  for(const mod of modules)for(const dep of Object.values(mod.result.imports)){
    if(dep.file==='./'+frame)frameKeys.add(dep.export);
    if(dep.file==='./'+vendor)vendorKeys.add(dep.export);
  }
  // Framer Motion is retained as shipped, with the shared React host instance.
  let motion=retain('vendor-motion-DKLOEafD.js','sources/vendor-motion-original.js');
  const motionAST=parse(motion,{sourceType:'module'});
  for(const node of motionAST.program.body)if(node.type==='ImportDeclaration'){
    if(node.source.value!=='./'+vendor)throw Error('Unexpected motion dependency '+node.source.value);
    for(const spec of node.specifiers)vendorKeys.add(spec.imported.name);
  }
  motion=motion.replaceAll('./'+vendor,'./sidebar-vendor.mjs');
  fs.writeFileSync(path.join(cache,'sources/renderer-motion.mjs'),motion);
  const presence=retain('cb6c4b462-DaZMMXD8.js','sources/presence-original.js').replaceAll('./'+vendor,'./sidebar-vendor.mjs').replaceAll('./vendor-motion-DKLOEafD.js','./renderer-motion.mjs');
  fs.writeFileSync(path.join(cache,'sources/renderer-presence.mjs'),presence);
  const aliases=prepareSidebarReference({assets,cache,base,retain,evidence,extraFrameKeys:[...frameKeys],extraVendorKeys:[...vendorKeys]});
  aliases['@reference/vendor']=path.join(cache,'sources/sidebar-vendor.mjs');
  // Pure Shiki and grammar graph. These ESM files load locally and lazily, rather
  // than baking every language into the chat bundle. Never load app bootstrap.
  const copied=new Set();
  function copyPure(file){
    if(copied.has(file))return;copied.add(file);
    let code=retain(file);
    if(file==='preload-helper-D0dM6GpB.js')code='export const t=load=>load(),n=error=>error;';
    const ast=parse(code,{sourceType:'module'}),deps=[];
    function walk(node){if(!node||typeof node!=='object')return;
      if((node.type==='ImportDeclaration'||node.type==='ExportNamedDeclaration'||node.type==='ExportAllDeclaration')&&node.source)deps.push(node.source.value);
      if(node.type==='CallExpression'&&node.callee.type==='Import'&&node.arguments[0]?.type==='StringLiteral')deps.push(node.arguments[0].value);
      for(const[key,value]of Object.entries(node))if(!['loc','start','end'].includes(key)){if(Array.isArray(value))value.forEach(walk);else if(value&&typeof value==='object')walk(value);}
    }walk(ast.program);
    for(const dep of deps){
      if(dep==='./'+vendor){
        if(file!=='vendor-markdown-g03xKyml.js')throw Error('App React dependency in lazy grammar '+file);
        code=code.replaceAll(dep,'./renderer-jsx.mjs');continue;
      }
      if(!/^\.\/[\w.-]+\.js$/.test(dep))throw Error('Unexpected pure dependency '+file+':'+dep);
      if(dep.startsWith('./shared-')&&!dep.startsWith('./shared-styles-'))throw Error('App module in lazy grammar '+dep);
      copyPure(dep.slice(2));
    }
    fs.writeFileSync(path.join(cache,'assets/v1',file),code);
  }
  for(const file of ['c2a6d07ee-BsCuu8dD.js','c52c5309a-BtVcklhE.js','c5a058668-DBnBP7Qc.js','c5d5b1bbe-31PVqlSC.js','cf2613ee5-Btwr9m9F.js','c98f11b7a-DyaVNKTh.js','cca15fd43-C_oOPIWW.js'])copyPure(file);
  const mathCSS=retain('cf1a02a1a-Bzv8x2Cs.css');
  for(const match of mathCSS.matchAll(/url\((?:"|')?(?:\/assets\/v1\/|\.\/)?([^)'"\s/]+\.(?:woff2?|ttf))(?:"|')?\)/g))retain(match[1]);
  // Only JSX element factories are needed by the parser's independent ESM
  // utility exports. There are no hooks or extra React root in this shim.
  fs.writeFileSync(path.join(cache,'sources/renderer-jsx-entry.mjs'),"export {Fragment as Ba,jsxs as Ha,jsx as Va} from 'react/jsx-runtime';");
  const pure=['vendor-zod-fszujTq6.js','shared-styles-euCkqVId.js','cfa251f33-BpNR2qgC.js'];
  // Locate the class map from its real import, so an upstream rename fails cleanly.
  pure[2]=prose.result.imports._t.file.slice(2);
  for(const file of pure)copyPure(file);
  const mappings={
    [vendor]:'sidebar-vendor.mjs',[frame]:'sidebar-frame.mjs',
    [panel.file]:panel.name+'.mjs',[titleParts.file]:titleParts.name+'.mjs',[titleString.file]:titleString.name+'.mjs',[fileNames.file]:fileNames.name+'.mjs',[filePath.file]:filePath.name+'.mjs',[fileTitle.file]:fileTitle.name+'.mjs',[fileIcon.file]:fileIcon.name+'.mjs',[tooltipSide.file]:tooltipSide.name+'.mjs',
    'vendor-markdown-g03xKyml.js':'markdown.mjs','vendor-motion-DKLOEafD.js':'renderer-motion.mjs',
    [layout.file]:layout.name+'.mjs',[utils.file]:utils.name+'.mjs',[tree.file]:tree.name+'.mjs',
    [approvalAttrs.file]:approvalAttrs.name+'.mjs',[approvalWindow.file]:approvalWindow.name+'.mjs',[artifactTypes.file]:artifactTypes.name+'.mjs',[languageLayout.file]:languageLayout.name+'.mjs',[questionHook.file]:questionHook.name+'.mjs',[questionDraft.file]:questionDraft.name+'.mjs',[questionStyles.file]:questionStyles.name+'.mjs',[statusClock.file]:statusClock.name+'.mjs',[statusRow.file]:statusRow.name+'.mjs',[messageWrapper.file]:messageWrapper.name+'.mjs',[messageStyle.file]:messageStyle.name+'.mjs',[append.file]:append.name+'.mjs',[direction.file]:direction.name+'.mjs',[core.file]:core.name+'.mjs'
  };
  const service={
    './preload-helper-D0dM6GpB.js':{n:'identity',t:'loadModule'},
    './shared-156-Ru-YXu9U.js':{Ws:'useEffectiveStreaming'},
    './vendor-all-0-CTKbbUUg.js':{a:'assert'},
    './shared-0-ByI5P0CP.js':{A_:'noop',Ju:'reportError',tp:'noop'},
    './vendor-intl-Db7hDWRO.js':{p:'useIntl',l:'IntlMessage',f:'identity'},
    './shared-25-BYAUD-Ab.js':{Zg:'useComputedFlag',Sn:'toggleSelection',Qm:'nativeMarkSchedule'},
    './shared-2-BoUuApp2.js':{sd:'plainQuestionText',X:'nativeMessageSize',Z:'nativeQueueLayout',Lt:'NativeFileGlyph',Rt:'nativeGlyphForExtension'},
  };
  for(const mod of modules){
    let imports=[],hostImports=Object.entries(mod.host).map(([binding,exp])=>`${exp} as ${binding}`);
    for(const[binding,dep]of Object.entries(mod.result.imports)){
      const exp=service[dep.file]?.[dep.export];
      if(exp){hostImports.push(`${exp} as ${binding}`);continue;}
      const file=dep.file.slice(2),dest=mappings[file];
      if(dest){imports.push(`import {${dep.export} as ${binding}} from './${dest}';`);continue;}
      if(pure.includes(file)){imports.push(`import {${dep.export} as ${binding}} from '../assets/v1/${file}';`);continue;}
      throw Error('Unmapped renderer import '+mod.name+' '+binding+' '+dep.file+':'+dep.export);
    }
    if(hostImports.length)imports.push(`import {${hostImports.join(',')}} from ${host};`);
    const exported=Object.entries(exportsOf(mod.file)).filter(([,name])=>mod.result.declarations.some(d=>d.name===name)).map(([exp,name])=>`${name} as ${exp}`);
    const extra=mod===core?'s_ as StreamingMarkdown,Kv as CodeComponents,xb as HumanText,Qv as normalizeInline,qv as colorPattern,Jv as ColorSwatch,qg as useBlockStreaming,Kg as BlockStreamingContext,Tf as useReferenceStream,um as animateChatDelta,Bu as ToolSyntaxHighlighter,Uu as useToolCodeSize,Eo as OversizedToolCode':mod===prose?'oc as ProseContext,Us as ProseStreamingContext,Kc as tableOptions':mod===timeline?'MW as Timeline,YH as ToolHeader,JH as ToolDetails,GH as TimelineRow,OW as selectVisibleBlocks,zU as ThoughtBody':mod===math?'Ve as latexPlugin,m as mathAccessibility':mod===deleteDialog?'Ld as DeleteDialog':mod===card?'b as ApprovalCard':mod===decisions?'eS as ApprovalDecisions':mod===messages?'pn as MessageList':'';
    let code=imports.join('\n')+'\n'+mod.result.declarations.map(d=>d.code).join('\n')+'\nexport {'+exported.concat(extra?[extra]:[]).join(',')+'};\n';
    if(mod===statusMark)code=code.replace(/import\("\.\/([\w.-]+\.js)"\)/g,(_,file)=>`import("plaude-chat://reference/assets/v1/${file}")`);
    if(mod===core)code=code.replace(/import\("\.\/([\w.-]+\.js)"\)/g,(_,file)=>`import("plaude-chat://reference/assets/v1/${file}")`);
    if(mod===layout)code=code.replaceAll('./cb6c4b462-DaZMMXD8.js','./renderer-presence.mjs')+'\nexport {am as initializePresence};\n';
    fs.writeFileSync(path.join(cache,'sources',mod.name+'.mjs'),code);
    evidence.push({file:mod.file,roots:mod.roots,sha256:crypto.createHash('sha256').update(mod.result.source).digest('hex'),spans:mod.result.declarations.map(({name,start,end})=>({name,start,end})),imports:mod.result.imports,hostBindings:mod.host});
  }
  // Preserve the original component mapping as well as each implementation.
  fs.appendFileSync(path.join(cache,'sources/renderer-prose.mjs'),`\nexport const responseComponents={h1:dc(1,"mt-3 -mb-1 text-[1.375rem] font-bold break-words"),h2:dc(2,"mt-3 -mb-1 text-[1.125rem] font-bold break-words"),h3:dc(3,"mt-2 -mb-1 text-base font-bold break-words"),h4:dc(4,"mt-2 -mb-1 text-base font-bold break-words"),h5:dc(5,"mt-2 -mb-1 text-sm font-bold break-words"),h6:dc(6,"mt-2 -mb-1 text-sm font-semibold break-words"),p:fc,li:hc,ul:gc,ol:_c,blockquote:mc,pre:yc,code:bc,table:Mc,thead:Nc,tr:Pc,td:Ic,th:Lc,hr:Rc};`);
  aliases['@reference/renderer-core']=path.join(cache,'sources/renderer-core.mjs');
  aliases['@reference/tool-code']=prepareToolCodeReference({base,cache,evidence});
  aliases['@reference/prose']=path.join(cache,'sources/renderer-prose.mjs');
  aliases['@reference/timeline']=path.join(cache,'sources/renderer-timeline.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-thought-summary.mjs'),'\nexport {Th as thoughtSummary};');
  aliases['@reference/thought-summary']=path.join(cache,'sources/renderer-thought-summary.mjs');
  aliases['@reference/tool-summary']=path.join(cache,'sources/renderer-tool-summary.mjs');
  aliases['@reference/shimmer']=aliases['@reference/sidebar-ui'];
  aliases['@reference/presence']=path.join(cache,'sources/renderer-layout.mjs');
  aliases['@reference/delete']=path.join(cache,'sources/renderer-delete.mjs');
  aliases['@reference/approval-card']=path.join(cache,'sources/renderer-approval-card.mjs');
  aliases['@reference/decisions']=path.join(cache,'sources/renderer-decisions.mjs');
  aliases['@reference/message-list']=path.join(cache,'sources/renderer-message-list.mjs');
  aliases['@reference/math']=path.join(cache,'sources/renderer-math.mjs');
  aliases['@reference/artifact-types']=path.join(cache,'sources/renderer-artifact-types.mjs');
  aliases['@reference/file-glyphs']=path.join(cache,'sources/renderer-file-glyphs.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-shortcuts.mjs'),'\nexport {Y as ShortcutSection,Z as ShortcutRow,be as ShortcutsRegion};');
  fs.appendFileSync(path.join(cache,'sources/renderer-shortcut-modal.mjs'),'\nexport {jz as ShortcutsModal};');
  aliases['@reference/shortcuts']=path.join(cache,'sources/renderer-shortcuts.mjs');
  aliases['@reference/shortcut-modal']=path.join(cache,'sources/renderer-shortcut-modal.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-language.mjs'),'\nexport {z as LanguagePicker};');
  aliases['@reference/language']=path.join(cache,'sources/renderer-language.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-question.mjs'),'\nexport {Qc as AskUserQuestion};');
  aliases['@reference/question']=path.join(cache,'sources/renderer-question.mjs');
  aliases['@reference/selection']=path.join(cache,'sources/renderer-selection.mjs');
  aliases['@reference/question-text']=path.join(cache,'sources/renderer-question-text.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-status.mjs'),'\nexport {_J as TurnStatus};');
  fs.appendFileSync(path.join(cache,'sources/renderer-status-mark.mjs'),'\nexport {Q as TurnMark};');
  aliases['@reference/status-mark']=path.join(cache,'sources/renderer-status-mark.mjs');
  aliases['@reference/mark-schedule']=path.join(cache,'sources/renderer-mark-schedule.mjs');
  aliases['@reference/status']=path.join(cache,'sources/renderer-status.mjs');
  aliases['@reference/message-utils']=path.join(cache,'sources/renderer-message-utils.mjs');
  fs.appendFileSync(path.join(cache,'sources/renderer-task-panel.mjs'),'\nexport {R as PanelSection,I as PanelStack,v as PanelHosted,S as PanelStyle,D as panelChrome};');
  fs.appendFileSync(path.join(cache,'sources/renderer-task-file.mjs'),'\nexport {Sv as TaskFileRow};');
  aliases['@reference/task-panel']=path.join(cache,'sources/renderer-task-panel.mjs');
  aliases['@reference/task-file']=path.join(cache,'sources/renderer-task-file.mjs');
  return {aliases,lazyFiles:[...copied,'renderer-jsx.mjs'],jsxEntry:path.join(cache,'sources/renderer-jsx-entry.mjs')};
}
