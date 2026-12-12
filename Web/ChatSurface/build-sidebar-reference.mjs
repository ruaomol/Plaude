import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';

// Inert dependency extraction. Keep the shipped CDS/Base UI implementation;
// replace React package instances and app services, never the menu/row logic.
export function prepareSidebarReference({assets,cache,base,retain,evidence,extraFrameKeys=[],extraVendorKeys=[]}) {
  const files={frame:'shared-frame-BfjMqbuN.js',vendor:'vendor-frame-DfPJ1QmD.js',rows:'shared-18-Bgwqmar_.js',filter:'shared-21-Cbc3qlan.js'};
  const exportNames=file=>Object.fromEntries(parse(fs.readFileSync(path.join(assets,file),'utf8'),{sourceType:'module'}).program.body.filter(node=>node.type==='ExportNamedDeclaration').flatMap(node=>node.specifiers).map(node=>[node.exported.name,node.local.name]));
  const frameExports=exportNames(files.frame),vendorExports=exportNames(files.vendor);
  function write(file,roots,external,header,exports,name,initializers=[]) {
    retain(file,'sources/'+file);
    const result=closure(file,roots,external,assets),destination=path.join(cache,'sources/'+name+'.mjs');
    if(roots.some(root=>!result.declarations.some(d=>d.name===root)))throw Error('Missing sidebar reference: '+file);
    const registrations=parse(result.source,{sourceType:'module'}).program.body.filter(node=>node.type==='ExpressionStatement'&&node.expression.type==='CallExpression'&&initializers.includes(node.expression.callee.name));
    if(initializers.some(name=>!registrations.some(node=>node.expression.callee.name===name)))throw Error('Missing original initializer '+file);
    evidence.push({file,roots,sha256:crypto.createHash('sha256').update(result.source).digest('hex'),spans:[...result.declarations.map(({name,start,end})=>({name,start,end})),...registrations.map(({start,end})=>({name:'initializer',start,end}))],imports:result.imports,hostBindings:external});
    fs.writeFileSync(destination,header+'\n'+[...result.declarations,...registrations.map(node=>({start:node.start,code:result.source.slice(node.start,node.end)}))].sort((a,b)=>a.start-b.start).map(d=>d.code).join('\n')+'\nexport {'+exports+'};\n');
    return {result,destination};
  }
  const rowHost=['Q','Mp','fn','$h','pe','ce','wp','gp'];
  const rowRoots=['LE','fD','sD','xD','LD','YD','ND'];
  const rowClosure=closure(files.rows,rowRoots,rowHost,assets);
  const frameKeys=new Set(['qa','cl','Hl','Oc','Ci','Js','$c','tl',...extraFrameKeys]);
  for(const value of Object.values(rowClosure.imports))if(value.file==='./'+files.frame)frameKeys.add(value.export);
  const frameRoots=[...frameKeys].map(key=>frameExports[key]);
  const frameClosure=closure(files.frame,frameRoots,['Hr'],assets);
  const vendorKeys=new Set(extraVendorKeys);
  for(const value of [...Object.values(frameClosure.imports),...Object.values(rowClosure.imports)])if(value.file==='./'+files.vendor)vendorKeys.add(value.export);
  // uU's direction hook and classname combiner.
  const filterClosure=closure(files.filter,['uU'],[],assets);
  for(const value of Object.values(filterClosure.imports))if(value.file==='./'+files.vendor)vendorKeys.add(value.export);
  const vendorRoots=[...vendorKeys].map(key=>vendorExports[key]);
  vendorRoots.push('Ar'); // Base UI's store hook registers a module initializer.
  const vendor=write(files.vendor,vendorRoots,['a','o','i','se','fe'],
    `import * as React from 'react';import * as ReactDOM from 'react-dom';import * as JSX from 'react/jsx-runtime';import {i as e,t as n} from './rolldown-runtime-C3OYiQ02.js';const a=React,o=React,i=()=>React,se=()=>ReactDOM,fe=JSX;`,
    [...vendorKeys].map(key=>vendorExports[key]+' as '+key).join(','),'sidebar-vendor',['Ar']);
  const importsFor=(imports,source,destination)=>{
    const specs=Object.entries(imports).filter(([,value])=>value.file==='./'+source).map(([local,value])=>value.export+' as '+local);
    return specs.length?`import {${specs.join(',')}} from './${destination}.mjs';`:'';
  };
  const frame=write(files.frame,frameRoots,['Hr'],
    importsFor(frameClosure.imports,files.vendor,'sidebar-vendor')+`\nimport {n as e} from './rolldown-runtime-C3OYiQ02.js';const n=load=>load(),t=error=>error,Hr=()=>Promise.resolve(null);`,
    [...frameKeys].map(key=>frameExports[key]+' as '+key).join(','),'sidebar-frame');
  // CDS lazily loads its original Spark strip. Keep this independent module local.
  fs.writeFileSync(frame.destination,fs.readFileSync(frame.destination,'utf8').replaceAll('./cf2613ee5-Btwr9m9F.js','plaude-chat://reference/assets/v1/cf2613ee5-Btwr9m9F.js'));
  // Expose the original Base UI positioner's public props through CDS's thin
  // wrapper. A detached, user-moved window owns its coordinates; the original
  // portal, focus manager, popup surface and automatic placement remain intact.
  // Check the pinned spans so an upstream change cannot silently miswire it.
  let frameSource=fs.readFileSync(frame.destination,'utf8');
  for(const [before,after] of [
    ['collisionPadding:u,padding:d=', 'collisionPadding:u,positionerProps:hostPositioner,padding:d='],
    ['anchor:c,collisionPadding:u,...C?ay:{}', 'anchor:c,collisionPadding:u,...hostPositioner,...C?ay:{}']
  ]) {
    if(frameSource.split(before).length!==2)throw Error('CDS positioner adapter span changed: '+before);
    frameSource=frameSource.replace(before,after);
  }
  fs.writeFileSync(frame.destination,frameSource);
  evidence.push({adapter:'CDS Popover positionerProps',source:files.frame,behavior:'Forward native Base UI positioner options; original popup and focus unchanged.'});
  const host=JSON.stringify(path.join(base,'sidebar-host.jsx'));
  const rows=write(files.rows,rowRoots,rowHost,
    importsFor(rowClosure.imports,files.vendor,'sidebar-vendor')+importsFor(rowClosure.imports,files.frame,'sidebar-frame')+
    `\nimport {useIntl as Q,mergeRefs as Mp,useStableCallback as fn,NativeInputHost as $h,ownerWindow as pe,ownerWindow as ce,inlineSide as wp,navigationClasses as gp} from ${host};`,
    'LE as SidebarRow,fD as groupLabel,sD as RowMenuButton,xD as NavigationList,LD as SettledMark,YD as StatusAction,ND as StatusDot','sidebar-rows');
  const submenu=write(files.filter,['uU'],[],
    importsFor(filterClosure.imports,files.vendor,'sidebar-vendor')+importsFor(filterClosure.imports,files.frame,'sidebar-frame')+`\nimport {inlineSide as xp} from ${host};`,
    'uU as FilterSubmenu','sidebar-filter');
  return {'@reference/sidebar-ui':frame.destination,'@reference/sidebar-rows':rows.destination,'@reference/sidebar-filter':submenu.destination};
}
