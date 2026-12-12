import React,{useId,useState} from 'react';
import {createLibrary,defineComponent,reactive,useFormName,useIsStreaming,useStateField,useTriggerAction} from '@openuidev/react-lang';
import {z} from 'zod/v4';
import {cl as ReferenceButton,ho as ReferenceInput,Qi as ReferenceTextArea,ui as ReferenceCheckbox,Ci as ReferenceSegments,Zi as ReferencePopover,qa as ReferenceMenu} from '@reference/sidebar-ui';
import {ReferenceContent} from '../reference-markdown.jsx';
import {CodeMarkdown} from '../code-markdown.jsx';
import {ui} from '../localization.mjs';
import {Glyph} from './glyph.jsx';
import {useIntelligentHost} from './host.jsx';
import * as layout from './vendor/components/layout';
import * as text from './vendor/components/text';
import * as controls from './vendor/components/controls';
import {Chart} from './vendor/components/chart';
import {Table} from './vendor/components/table';
import {Carousel,Flashcard,Quote,Popover as UpstreamPopover,Code as UpstreamCode,MathBlock as UpstreamMath} from './vendor/components/extra';
import {svgComponents} from './vendor/components/svg';
import {functions} from './vendor/functions';
import {actions} from './vendor/actions';

const adapt=(original,component)=>defineComponent({...original,component});
function NativeButton({props,iconOnly=false}){
  const trigger=useTriggerAction(),form=useFormName(),streaming=useIsStreaming();
  const label=props.label||props.icon||'';
  return <ReferenceButton type="button" variant={props.variant==='solid'||!props.variant?'primary':props.variant==='ghost'?'ghost':'secondary'} size={props.size==='lg'?'lg':props.size==='sm'?'sm':'md'} iconOnly={iconOnly} aria-label={iconOnly?label:undefined} icon={props.icon?<Glyph name={props.icon} size={16}/>:undefined} disabled={Boolean(props.disabled||streaming)} className={props.block?'iui-block':undefined} onClick={()=>{if(props.action||!iconOnly)void trigger(label,form,props.action);}}>{iconOnly?undefined:label}</ReferenceButton>;
}
const Button=adapt(controls.Button,p=><NativeButton {...p}/>),IconButton=adapt(controls.IconButton,p=><NativeButton {...p} iconOnly/>);
function useField(value,label,statementId){const id=useId();return useStateField(label||statementId||id,value);}
function Field({label,children}){return label?<label className="iui-field"><span className="iui-label">{label}</span>{children}</label>:children;}
const Input=adapt(controls.Input,function Input({props,statementId}){
  const field=useField(props.value,props.label,statementId),[draft,setDraft]=useState(null),live=useIsStreaming(),numeric=props.type==='number';
  return <Field label={props.label}><ReferenceInput value={draft??String(field.value??'')} disabled={live} inputMode={numeric?'decimal':undefined} placeholder={props.placeholder} aria-label={props.label||props.placeholder} onBlur={()=>setDraft(null)} onChange={event=>{
    const value=event.target.value;if(!numeric)return field.setValue(value);setDraft(value);const n=Number(value.replace(/,/g,''));if(!value.trim())field.setValue(null);else if(Number.isFinite(n))field.setValue(n);
  }}/></Field>;
});
const TextArea=adapt(controls.TextArea,function TextArea({props,statementId}){
  const field=useField(props.value,props.label,statementId),live=useIsStreaming();
  return <Field label={props.label}><ReferenceTextArea value={String(field.value??'')} disabled={live} rows={Math.min(20,Math.max(2,Math.round(props.rows??3)))} placeholder={props.placeholder} aria-label={props.label||props.placeholder} onChange={event=>field.setValue(event.target.value)}/></Field>;
});
const Checkbox=adapt(controls.Checkbox,function Checkbox({props,statementId}){
  const field=useField(props.checked,props.label,statementId),live=useIsStreaming();
  return <ReferenceCheckbox label={props.label} checked={field.value===true} disabled={live} className={props.lineThrough&&field.value?'claude-ui-done':undefined} onCheckedChange={checked=>field.setValue(checked===true)}/>;
});
const choices=options=>(Array.isArray(options)?options.flat():[]).filter(Boolean).map(x=>typeof x==='string'?{value:x,label:x}:x);
const SegmentedControl=adapt(controls.SegmentedControl,function SegmentedControl({props,statementId}){
  const field=useField(props.value,null,statementId),live=useIsStreaming();return <ReferenceSegments segments={choices(props.options)} value={String(field.value??'')} disabled={live} fullWidth={props.block} onChange={field.setValue}/>;
});
const Select=adapt(controls.Select,function Select({props,statementId}){
  const field=useField(props.value,props.label,statementId),live=useIsStreaming(),[open,setOpen]=useState(false),options=choices(props.options),selected=options.find(x=>x.value===field.value);
  return <Field label={props.label}><ReferenceMenu.Root open={open} onOpenChange={setOpen}><ReferenceMenu.Trigger render={<ReferenceButton variant="secondary" disabled={live} aria-label={props.label||props.placeholder} icon={<Glyph name="ChevronDown" size={14}/>} iconPosition="end">{selected?.label||props.placeholder||ui('请选择')}</ReferenceButton>}/><ReferenceMenu.Popup>{options.map(option=><ReferenceMenu.Item key={option.value} onClick={()=>field.setValue(option.value)} icon={field.value===option.value?<Glyph name="Check" size={14}/>:undefined}>{option.label}</ReferenceMenu.Item>)}</ReferenceMenu.Popup></ReferenceMenu.Root></Field>;
});
const Markdown=adapt(text.Markdown,({props})=>{
  const host=useIntelligentHost();return host.surface==='code'?<CodeMarkdown text={String(props.text??'')} files={host.files}/>:<ReferenceContent text={String(props.text??'')} files={host.files}/>;
});
const Code=adapt(UpstreamCode,({props})=>{
  const host=useIntelligentHost(),code=String(props.code??''),fence='`'.repeat(Math.max(3,...[...code.matchAll(/`+/g)].map(x=>x[0].length+1)));
  const content=fence+String(props.language??'').replace(/[^\w+-]/g,'')+'\n'+code+'\n'+fence;
  return host.surface==='code'?<CodeMarkdown text={content}/>:<ReferenceContent text={content}/>;
});
const MathBlock=adapt(UpstreamMath,({props})=><ReferenceContent text={props.inline?'$'+props.tex+'$':'$$\n'+props.tex+'\n$$'}/>);
const Popover=adapt(UpstreamPopover,function NativePopover({props,renderNode}){
  const [open,setOpen]=useState(false);
  const render=v=>typeof v==='string'?v:renderNode(Array.isArray(v)?v:[v]);
  return <ReferencePopover.Root open={open} onOpenChange={setOpen}><ReferencePopover.Trigger render={<ReferenceButton variant="ghost" size="sm">{render(props.trigger)}</ReferenceButton>}/><ReferencePopover.Popup padding="md" scrollFade={false} aria-label={ui('详细信息')}>{render(props.content)}</ReferencePopover.Popup></ReferencePopover.Root>;
});

// Photos use only registered attachments. External content stays behind native
// link actions; there is no Next /api server or model-controlled fetch in WebKit.
const Image=defineComponent({name:'Image',props:z.object({src:z.string(),alt:z.string(),aspectRatio:z.number().optional(),radius:z.any().optional(),fit:z.enum(['cover','contain']).optional()}),description:'Image from an attached file id, absolute path or attachment URL from this conversation.',component:({props})=>{
  const host=useIntelligentHost(),file=host.files.find(x=>[x.id,x.path,x.href].includes(props.src)),src=file?.thumbnail;
  return src?<img className="claude-ui-image" src={src} alt={props.alt} style={{objectFit:props.fit||'contain'}}/>:<p className="iui-caption">{props.alt}</p>;
}});
const Icon=defineComponent({name:'Icon',props:z.object({name:z.string(),size:z.enum(['sm','md','lg','xl']).optional(),color:z.string().optional()}),description:'Bundled Claude product icon by name.',component:({props})=><span className="iui-icon"><Glyph name={props.name} size={{sm:14,md:18,lg:24,xl:32}[props.size]||18}/></span>});
const MapMarker=defineComponent({name:'MapMarker',props:z.object({label:z.string(),lat:z.number(),lng:z.number(),category:z.string().optional(),icon:z.string().optional()}),description:'A place with known coordinates.',component:()=>null});
const MapView=defineComponent({name:'Map',props:z.object({markers:z.array(MapMarker.ref),route:z.boolean().optional(),selected:reactive(z.string().optional()),height:z.number().optional()}),description:'Coordinate overview with selectable places. Connecting lines show stop order, not street directions.',component:function NativeMap({props,statementId}){
  const state=useStateField(statementId,props.selected),streaming=useIsStreaming(),host=useIntelligentHost();
  const markers=(props.markers||[]).map(x=>x.props||x).filter(x=>Number.isFinite(x.lat)&&Math.abs(x.lat)<=90&&Number.isFinite(x.lng)&&Math.abs(x.lng)<=180).slice(0,64);
  if(!markers.length)return null;
  const xs=markers.map(x=>x.lng),ys=markers.map(x=>x.lat),minX=Math.min(...xs),minY=Math.min(...ys),dx=Math.max(.01,Math.max(...xs)-minX),dy=Math.max(.01,Math.max(...ys)-minY);
  const points=markers.map(x=>[40+(x.lng-minX)/dx*520,210-(x.lat-minY)/dy*170]);
  return <section className="claude-ui-map"><svg viewBox="0 0 600 250" role="img" aria-label={ui('地点概览')} style={{height:Math.min(480,Math.max(160,props.height||250))}}>{props.route&&<polyline points={points.map(p=>p.join(',')).join(' ')} fill="none" stroke="var(--iui-chart-1)" strokeDasharray="5 5"/>}{points.map(([x,y],i)=><g key={i}><circle cx={x} cy={y} r={14} fill={state.value===markers[i].label?'var(--iui-chart-1)':'var(--iui-ink)'}/><text x={x} y={y+4} textAnchor="middle" fill="var(--iui-canvas)" fontSize={12}>{i+1}</text></g>)}</svg><p className="iui-caption">{ui('地点概览 · 连线仅表示顺序')}</p><div className="iui-col">{markers.map((m,i)=><div className="iui-row" key={i}><ReferenceButton variant={state.value===m.label?'secondary':'ghost'} size="sm" disabled={streaming} onClick={()=>state.setValue(m.label)}>{i+1} · {m.label}</ReferenceButton><ReferenceButton variant="ghost" size="xs" disabled={streaming} aria-label={ui('在地图中打开')} onClick={()=>host.send('link','https://maps.apple.com/?ll='+m.lat+','+m.lng+'&q='+encodeURIComponent(m.label))}><Glyph name="arrow-up-right" size={14}/></ReferenceButton></div>)}</div></section>;
}});

export const library=createLibrary({root:'Col',components:[
  ...Object.values(layout),...Object.values(text).filter(x=>x.name!=='Markdown'),Markdown,
  ...Object.values(controls).filter(x=>!['Button','IconButton','Input','TextArea','Checkbox','SegmentedControl','Select'].includes(x.name)),Button,IconButton,Input,TextArea,Checkbox,SegmentedControl,Select,
  Chart,Table,Carousel,Flashcard,Quote,Code,MathBlock,Popover,Icon,Image,MapMarker,MapView,...svgComponents,
],functions,actions});
export const promptOptions={preamble:"Reference for the optional Plaude interactive content block. Preserve the current assistant identity, Pi tools and user preferences.",inlineMode:true,bindings:true,builtinFunctions:true,toolCalls:false,additionalRules:[
  'Use normal Markdown for ordinary prose. For a useful calculator, editable plan, chart, quiz or diagram, put OpenUI Lang 1.0 in a top-level ```openui fence within the assistant answer. Start with root = Col(...) or root = Card(...). No bare programs, HTML, JSX, or JSON.',
  'Preserve the user language. Controls must update visible output locally using $variables and @Set. Prefer compact layouts, responsive Grid(..., ..., 220), neutral cards and modest headings. Claude provides typography, buttons, code and math; do not draw a replacement chat shell.',
  'There is no Query/Mutation tool provider, HtmlView, YouTube, SearchImage, network fetch, arbitrary JavaScript, or embedded browser. Image accepts existing conversation attachments only. Map is an honest coordinate overview; do not call its lines street routes. Never invent coordinates or source data.',
  '@OpenUrl opens a web link through the native app. @CopyToClipboard copies through the native clipboard. @ToAssistant places text and form values in the composer for the user to review and send. No automatic execution. Keep each program under 96 KiB.',
],examples:[`root = Card([Title("Budget", "md"), Slider($amount, 0, 1000, 10, "Amount"), Text("Remaining: " + @Format(1000 - $amount, "number", 0)), Button("Reset", @Reset($amount), "outline")], null, 4, 3)\n$amount = 300`]};
