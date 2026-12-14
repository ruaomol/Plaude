import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';
import {closure,clearClosureCache} from '../../Scripts/inspect-renderer-closure.mjs';

// The reviewed 5.11492.5 distribution is a build input. The installed Claude
// application is used only by the explicit capture/pin workflow.
export const desktopVersion='5.11492.5';
const frame='shared-frame-OqIZuVXu.js',vendor='vendor-frame-tF5X7Ppz.js';
export const desktopBindings={
  [vendor]:{i:'reactFactory',se:'jsxRuntime',ge:'reactDOM'},
  [frame]:{Mn:'noMobileSheets'},
  'preload-helper-B12_RuCn.js':{u:'loadLocal'},
  'vendor-intl-DCDIF963.js':{q:'useIntl',Gt:'FormattedMessage'},
  'c82492f2c-ClkNDsFq.js':{Pz:'useNativeRailStore'},
  'c73f45bc3-DPpxCR5t.js':{cs:'inertTelemetry',Pt:'featureOff'},
  'shared-0-heujONeF.js':{c6:'useNativeConfiguration',U:'inertTelemetry',Ps:'nativeLogger',pc:'nativeModuleScope',L:'nativeProtectedCall',cu:'featureOff',H:'nativeTelemetryRecorder'},
  'c3c3eda79-YiQR80pT.js':{ht:'NativeCatalogIcon',Ye:'NativeCatalogIcon',_t:'nativeConnectorPresentation',Yn:'NativeCatalogConnectorControl',w:'nativeNoPluginProjection',O:'featureOff',ye:'featureOff',S:'nativeNoTrust',bn:'nativeCatalogIdentity',Vt:'nativeCatalogByline',mt:'featureOff',ct:'NativeInputHost',rt:'NativeInputHost',vt:'NativeInputHost',bt:'NativeInputHost',gn:'NativeCatalogPassThrough',hn:'NativeInputHost'},
  'cc141fa17-j8V20UOw.js':{Oe:'NativeCatalogIcon',De:'NativeInputHost'},
  'c86c18ff2-abce0ZzK.js':{Oi:'NativeCatalogCarouselIcon'},
  'ccea1f474-D9tnpfvl.js':{U:'NativeCustomizationPromoArtwork',kp:'nativeCustomizationPromoItems',Ip:'nativeCustomizationPromoArt',Jp:'inertTelemetry',dm:'NativeCustomizationPromoControl',pm:'NativeInputHost',am:'NativeCustomizationPromoArtwork'},
  'c9ce8241a-Dops1pGs.js':{S:'useInertTelemetry',k:'NativeOrigin',w:'useProgressTone',O:'useNativeProgressEvents'},
  'shared-140-BBLKqt3h.js':{xd:'useCodeSectionCopy',EN:'NativeInputHost',xA:'nativeArtifactMenuDescriptor'},
  'c230724a2-B_vKOaFr.js':{Kl:'useNativeArtifactCreation',tc:'nativeArtifactMenu',Jc:'useNativeArtifactBanners',Ic:'featureOff'},
  'c8a1f083a-E56rkOZA.js':{V:'NativeArtifactThumbnail'},
  'ce716e031-EQ9IUAzM.js':{Ye:'nativeArtifactAnchor',Je:'useNativeArtifactLink'},
  'c93fb40ec-BvcugvYK.js':{s:'useNativeArtifactOwners'},
  'shared-33-CTzZG30c.js':{Q_:'featureOff',cg:'useNativeCustomizationPage',lg:'useNativeCustomizationToolbar',ug:'useNativeCustomizationSize',c_:'useNativeCustomizationPage',A_:'featureOff'},
  'shared-192-DxjWqStk.js':{YV:'useNativeDate'},
  'shared-1-DtdFVPvn.js':{j_:'inertTelemetry',pI:'featureOff'},
  'shared-160-CjqDUaEI.js':{So:'useNativePageBand'},
  'shared-25-CjQz8_zS.js':{B4:'useNativePaintReady'},
  'cc4cd7497-DvktXPWb.js':{re:'featureOff',z:'useIntl',R:'FormattedMessage',I:'useInertTelemetry',O:'featureOff',k:'useNativeArtifactStarterAvailability',D:'useNativeArtifactConnections',B:'useNativeArtifactDraftStarter',ee:'featureOn',Ze:'nativeArtifactStarterScope'},
};
const seeds={
  'cf74bc599-B4BR9v3I.js':['zR'],
  'c73f45bc3-DPpxCR5t.js':['ow'],
  'c82492f2c-ClkNDsFq.js':['Fv','Ev','jv','Zv','Mv','Qv','sv','xz','ez'],
  'c9ce8241a-Dops1pGs.js':['V'],
  'cc5a62f6f-B0wguYzY.js':['D','T'],
  'shared-18-BODM8r1p.js':['CU','zH','PU','hU','hee'],
  'shared-140-BBLKqt3h.js':['vd'],
  'c230724a2-B_vKOaFr.js':['Jl','Gc'],
  'cc4cd7497-DvktXPWb.js':['Je'],
  'c6d7d9bc6-CDoFqHKR.js':['mt'],
  'c2d9b9a76-BcGee88C.js':['y'],
  'cc8fbca95-Chi07ilU.js':['x'],
  'shared-9-D9vZBbBO.js':['Nh'],
  'c2719cf1b-B0-HB2oF.js':['$p','tm'],
  'c3c3eda79-YiQR80pT.js':['Tn','Bn','Nr'],
  'ccea1f474-D9tnpfvl.js':['im'],
  'c86c18ff2-abce0ZzK.js':['Dc','Lc'],
  'c25fac51d-CPmF0erC.js':['P','F','B','j'],
  'cfd5b0526-DZp76qCA.js':['y'],
  'shared-19-CuJAfC_8.js':['Sx','iC'],
  'cae01a6fc-DybK7nSo.js':['W','G','Y','X'],
  'cc141fa17-j8V20UOw.js':['Ft'],
  [frame]:['ya','Id','xs','QN','KO','KL','sT','yS','rf','IR','lz'],
  [vendor]:['zr'],
};

export function desktopGraph(assets,seeds,bindings=desktopBindings,limit=120) {
  const modules=new Map();
  function module(file) {
    file=file.replace(/^\.\//,'');
    if(modules.has(file))return modules.get(file);
    if(modules.size>=limit)throw Error('Desktop closure exceeds reviewed module limit at '+file);
    if(process.env.PLAUDE_TRACE_DESKTOP_GRAPH)process.stderr.write('desktop '+modules.size+' '+file+'\n');
    const source=fs.readFileSync(path.join(assets,file),'utf8'),ast=parse(source,{sourceType:'module'});
    const exports=Object.fromEntries(ast.program.body.filter(n=>n.type==='ExportNamedDeclaration').flatMap(n=>n.specifiers).map(n=>[n.exported.name,n.local.name]));
    const lazy=[],nodes=[ast];
    while(nodes.length){const node=nodes.pop();if(node.type==='ImportExpression'||node.type==='CallExpression'&&node.callee?.type==='Import')lazy.push(node.start);for(const child of Object.values(node)){if(Array.isArray(child)){for(const item of child)if(item?.type)nodes.push(item);}else if(child?.type)nodes.push(child);}}
    const initializers=(file==='c09f6b4e5-faizoY7g.js'?ast.program.body.filter(n=>n.type==='ExpressionStatement'):file===vendor?ast.program.body.filter(n=>n.type==='ExpressionStatement'&&n.expression.type==='CallExpression'&&n.expression.callee.name==='zr'):[]).map(n=>({name:'initializer',start:n.start,end:n.end,code:source.slice(n.start,n.end)}));
    // Only the dependency analyzer retains a scoped AST. Keeping this metadata
    // parse too doubles the largest modules' AST/path memory during builds.
    const value={file,source,exports,lazy,initializers,roots:new Set(),requested:new Set(),result:null};
    // The shipped DnD package initializes enums and static sensor activators in
    // top-level statements. Retain the entire small UI package, including those
    // statements in source order, rather than leaving uninitialized bindings.
    if(file==='c09f6b4e5-faizoY7g.js')for(const node of ast.program.body) {
      if(node.type==='FunctionDeclaration')value.roots.add(node.id.name);
      if(node.type==='VariableDeclaration')for(const declaration of node.declarations) {
        if(declaration.id.type!=='Identifier')throw Error('Review desktop DnD binding pattern');
        value.roots.add(declaration.id.name);
      }
    }
    modules.set(file,value);return value;
  }
  for(const [file,roots] of Object.entries(seeds))for(const root of roots)module(file).roots.add(root);
  let changed=true;
  while(changed) {
    changed=false;
    for(const value of [...modules.values()]) {
      value.result=closure(value.file,[...value.roots],Object.keys(bindings[value.file]||{}),assets,true);
      for(const imported of Object.values(value.result.imports)) {
        if(!imported.file.startsWith('./'))throw Error('Unbound desktop import '+imported.file);
        if(imported.file.includes('vendor-datadog')) {
          if(process.env.PLAUDE_TRACE_DESKTOP_GRAPH)for(const entry of modules.values())process.stderr.write('roots '+entry.file+' '+[...entry.roots].join(',')+'\n');
          throw Error('Review desktop telemetry boundary '+value.file+' -> '+imported.export);
        }
        if(process.env.PLAUDE_TRACE_DESKTOP_GRAPH&&imported.file.includes('shared-0-'))process.stderr.write('service '+value.file+' -> '+imported.export+'\n');
        const dependency=module(imported.file),local=dependency.exports[imported.export];
        if(!local)throw Error('Missing desktop export '+imported.file+':'+imported.export);
        if(!dependency.roots.has(local)){dependency.roots.add(local);changed=true;}
        dependency.requested.add(imported.export);
      }
    }
  }
  return modules;
}

export function prepareDesktopReference({base,output,cache,referenceRoot,pinFrom}) {
  const pinned=path.resolve(base,'../../Resources/Reference/ClaudeDesktop');
  const assets=pinFrom?path.join(pinFrom,'assets/v1'):path.join(pinned,'assets/v1');
  const modules=desktopGraph(assets,seeds),files=new Set(modules.keys());
  const css='c6a992d55-k2XF_vDB.css',cssText=fs.readFileSync(path.join(assets,css),'utf8');
  files.add(css);
  for(const match of cssText.matchAll(/url\((?:["'])?\/assets\/v1\/([^)'"\s]+)/g))files.add(match[1]);
  if(pinFrom) {
    const capture=JSON.parse(fs.readFileSync(path.join(pinFrom,'CAPTURE.json'),'utf8'));
    if(capture.version!==desktopVersion||capture.archiveSHA256!=='1d55d633d14aede748af3cb22c244f4ddc2f795d9b1153b175b993ae5d46aa1b')throw Error('Unexpected desktop capture');
    fs.mkdirSync(path.join(pinned,'assets/v1'),{recursive:true});
    for(const file of files)fs.copyFileSync(path.join(assets,file),path.join(pinned,'assets/v1',file));
    fs.writeFileSync(path.join(pinned,'SOURCE.json'),JSON.stringify({version:desktopVersion,bundleID:capture.bundleID,
      archive:capture.archive,archiveSHA256:capture.archiveSHA256,scope:'Reviewed static UI dependency closure; no account or runtime service',
      files:[...files].sort().map(file=>({file,sha256:crypto.createHash('sha256').update(fs.readFileSync(path.join(assets,file))).digest('hex')}))},null,2)+'\n');
  }
  const provenance=JSON.parse(fs.readFileSync(path.join(pinned,'SOURCE.json'),'utf8'));
  if(provenance.version!==desktopVersion)throw Error('Desktop version mismatch');
  for(const entry of provenance.files)if(crypto.createHash('sha256').update(fs.readFileSync(path.join(pinned,'assets/v1',entry.file))).digest('hex')!==entry.sha256)throw Error('Desktop source mismatch: '+entry.file);
  for(const file of files)if(!provenance.files.some(entry=>entry.file===file))throw Error('Unpinned desktop dependency: '+file);
  const generated=path.join(cache,'desktop-'+desktopVersion);
  fs.mkdirSync(generated,{recursive:true});
  const evidence=[],hostPath=JSON.stringify(path.join(base,'desktop-host.jsx'));
  const publicNames={
    'cf74bc599-B4BR9v3I.js':{zR:'RailCards'},
    'c73f45bc3-DPpxCR5t.js':{ow:'RailCard'},
    'c82492f2c-ClkNDsFq.js':{Fv:'RailRowMark',Ev:'RailPath',jv:'RailIcon',Zv:'RailSetting',Mv:'RailRow',Qv:'RailRowButton',sv:'railRowButtonClass',xz:'RailSessionContext',ez:'RailPopoutContext'},
    'c9ce8241a-Dops1pGs.js':{V:'ProgressList'},
    'cc5a62f6f-B0wguYzY.js':{D:'PanelStyleContext',T:'RailPanelStyle'},
    'shared-18-BODM8r1p.js':{CU:'GroupLabel',zH:'SidebarRow',PU:'NavigationList',hU:'RowMenuButton',hee:'Tabs'},
    'shared-140-BBLKqt3h.js':{vd:'CodeSectionCopy'},
    'c230724a2-B_vKOaFr.js':{Jl:'ArtifactNewButton',Gc:'ArtifactGallery'},
    'cc4cd7497-DvktXPWb.js':{Je:'ArtifactEmptyState'},
    'c6d7d9bc6-CDoFqHKR.js':{mt:'ArtworkGrain'},
    'c2d9b9a76-BcGee88C.js':{y:'Slider'},
    'cc8fbca95-Chi07ilU.js':{x:'Flipbook'},
    'shared-9-D9vZBbBO.js':{Nh:'GalleryGridTokens'},
    'c2719cf1b-B0-HB2oF.js':{$p:'renderModElement',tm:'withinModBudget'},
    'c3c3eda79-YiQR80pT.js':{Tn:'DirectoryCard',Bn:'ConnectorDirectoryCard',Nr:'PluginDirectoryCard'},
    'ccea1f474-D9tnpfvl.js':{im:'DiscoverPromo'},
    'c86c18ff2-abce0ZzK.js':{Dc:'DirectoryHeading',Lc:'ConnectorCarousel'},
    'c25fac51d-CPmF0erC.js':{P:'LibraryScope',F:'LibrarySort',B:'LibraryAdd',j:'LibraryToolbar'},
    'cfd5b0526-DZp76qCA.js':{y:'DirectoryFilterTrigger'},
    'shared-19-CuJAfC_8.js':{Sx:'IntegrationIdentity',iC:'IntegrationDetailLayout'},
    'cc141fa17-j8V20UOw.js':{Ft:'ConnectorDetailIdentity'},
    'cae01a6fc-DybK7nSo.js':{W:'IntegrationSectionHeading',G:'IntegrationDescription',Y:'IntegrationMetadataSection',X:'IntegrationMetadataRow'},
    [frame]:{ya:'Provider',Id:'Button',xs:'Icon',QN:'TextArea',KO:'Menu',KL:'SegmentedControl',sT:'TextInput',yS:'Dialog',rf:'Card',IR:'Switch',lz:'Field'},
  };
  for(const value of modules.values()) {
    const headers=[],groups=new Map();
    for(const [local,imported] of Object.entries(value.result.imports)) {
      if(!groups.has(imported.file))groups.set(imported.file,[]);
      groups.get(imported.file).push(imported.export+' as '+local);
    }
    for(const [file,imports] of groups)headers.push(`import {${imports.join(',')}} from ${JSON.stringify(file)};`);
    const bindings=desktopBindings[value.file]||{};
    if(Object.keys(bindings).length)headers.push(`import {${Object.entries(bindings).map(([local,host])=>host+' as '+local).join(',')}} from ${hostPath};`);
    const spans=[...new Map(value.result.declarations.map(d=>[d.start,d])).values(),...value.initializers].sort((a,b)=>a.start-b.start);
    // Inspect syntax rather than matching strings: the original lazy-module
    // inspector itself contains the literal "import(" without importing code.
    const retainedLazy=spans.filter(span=>value.lazy.some(start=>start>=span.start&&start<span.end));
    if(retainedLazy.length)throw Error('Unreviewed desktop lazy dependency: '+value.file+' '+retainedLazy.map(span=>span.name).join(','));
    const exports=[...value.requested].map(key=>value.exports[key]+' as '+key);
    for(const [local,name] of Object.entries(publicNames[value.file]||{}))exports.push(local+' as '+name);
    fs.writeFileSync(path.join(generated,value.file),headers.join('\n')+'\n'+spans.map(d=>d.code).join('\n')+'\nexport {'+exports.join(',')+'};\n');
    evidence.push({file:value.file,sha256:crypto.createHash('sha256').update(value.source).digest('hex'),roots:[...value.roots],hostBindings:bindings,spans:spans.map(({name,start,end})=>({name,start,end}))});
  }
  copyDesktopReference({base,referenceRoot});
  fs.writeFileSync(path.join(output,'desktop-source-ranges.json'),JSON.stringify({version:desktopVersion,archiveSHA256:provenance.archiveSHA256,modules:evidence},null,2));
  clearClosureCache();
  return {'@desktop/ui':path.join(generated,frame),'@desktop/rail':path.join(generated,'cf74bc599-B4BR9v3I.js'),
    '@desktop/card':path.join(generated,'c73f45bc3-DPpxCR5t.js'),'@desktop/row':path.join(generated,'c82492f2c-ClkNDsFq.js'),
    '@desktop/progress':path.join(generated,'c9ce8241a-Dops1pGs.js'),'@desktop/panel':path.join(generated,'cc5a62f6f-B0wguYzY.js'),
    '@desktop/sidebar':path.join(generated,'shared-18-BODM8r1p.js'),'@desktop/section-copy':path.join(generated,'shared-140-BBLKqt3h.js'),
    '@desktop/artifacts':path.join(generated,'c230724a2-B_vKOaFr.js'),
    '@desktop/artifact-empty':path.join(generated,'cc4cd7497-DvktXPWb.js'),
    '@desktop/artwork-grain':path.join(generated,'c6d7d9bc6-CDoFqHKR.js'),
    '@desktop/slider':path.join(generated,'c2d9b9a76-BcGee88C.js'),
    '@desktop/creative-flipbook':path.join(generated,'cc8fbca95-Chi07ilU.js'),
    '@desktop/gallery-tokens':path.join(generated,'shared-9-D9vZBbBO.js'),
    '@desktop/mod-elements':path.join(generated,'c2719cf1b-B0-HB2oF.js'),
    '@desktop/discover-promo':path.join(generated,'ccea1f474-D9tnpfvl.js'),
    '@desktop/directory-card':path.join(generated,'c3c3eda79-YiQR80pT.js'),
    '@desktop/directory':path.join(generated,'c86c18ff2-abce0ZzK.js'),
    '@desktop/library-toolbar':path.join(generated,'c25fac51d-CPmF0erC.js'),
    '@desktop/connector-detail':path.join(generated,'cc141fa17-j8V20UOw.js'),
    '@desktop/integration-layout':path.join(generated,'shared-19-CuJAfC_8.js'),
    '@desktop/integration-description':path.join(generated,'cae01a6fc-DybK7nSo.js'),
    '@desktop/directory-filter':path.join(generated,'cfd5b0526-DZp76qCA.js')};
}

export function copyDesktopReference({base,referenceRoot}) {
  const pinned=path.resolve(base,'../../Resources/Reference/ClaudeDesktop'),destination=path.join(referenceRoot,'desktop-'+desktopVersion);
  const source=JSON.parse(fs.readFileSync(path.join(pinned,'SOURCE.json'),'utf8'));
  if(source.version!==desktopVersion)throw Error('Desktop asset version mismatch');
  fs.mkdirSync(destination,{recursive:true});
  for(const entry of source.files.filter(entry=>!entry.file.endsWith('.js'))) {
    const bytes=fs.readFileSync(path.join(pinned,'assets/v1',entry.file));
    if(crypto.createHash('sha256').update(bytes).digest('hex')!==entry.sha256)throw Error('Desktop asset mismatch: '+entry.file);
    fs.writeFileSync(path.join(destination,entry.file),entry.file.endsWith('.css')?bytes.toString().replaceAll('/assets/v1/','plaude-chat://reference/desktop-'+desktopVersion+'/'):bytes);
  }
}
