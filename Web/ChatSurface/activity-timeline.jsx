import React,{useContext,useState,useRef,useEffect,useLayoutEffect} from 'react';
import {Markdown} from './markdown.jsx';
import {RendererEnvironment} from './renderer-host.jsx';
import {Icon} from './reference-compat.jsx';
import {formatInterfaceMessage,ui,getIntl} from './localization.mjs';
import {pageURL,pageURLs,toolGlyph,activitySummaryData,toolDetailSections} from './model.mjs';
import {thoughtSummary} from '@reference/thought-summary';
import {Nr as toolCategorySummary} from '@reference/tool-summary';
import {Timeline,TimelineRow,ToolHeader,ToolDetails,ThoughtBody} from '@reference/timeline';
import {ToolSections} from './tool-code.jsx';
const toolLabel=item=>formatInterfaceMessage({defaultMessage:item.label||''});

function ThoughtText({item,active,animateText=true}) {
  const {onAction:bridge}=useContext(RendererEnvironment);
  return <ThoughtBody isStreaming={Boolean(active)}><Markdown text={item.text||''} streaming={Boolean(active&&animateText)} dialect="thought" onAction={bridge} className="thought-markdown"/></ThoughtBody>;
}
function PageRow({item,page,first,last}) {
  const {onAction:bridge}=useContext(RendererEnvironment);
  const [failed,setFailed]=useState(false);
  useEffect(()=>setFailed(false),[page.host]);
  const icon=page.host&&!item.pending&&!failed?<img className="page-favicon" alt="" referrerPolicy="no-referrer" onError={()=>setFailed(true)} src={`https://www.google.com/s2/favicons?domain=${encodeURIComponent(page.host)}&sz=32`}/>:<Icon name="Globe" customSize={18}/>;
  const header=page.href&&!item.pending
    ? <a className="page-link" href={page.href} onClick={event=>{event.preventDefault();bridge('link',page.href);}}><span className="page-address">{page.href}</span><span className="page-host">{page.host}</span><Icon name="ArrowOutSquare" customSize={14}/></a>
    : <span className={'page-row-label '+(item.pending?'pending-text':'')}>{page.search?'正在搜索网页':item.pending&&page.host?`正在读取 ${page.host}`:'正在读取网页'}</span>;
  return <TimelineRow icon={icon} header={header} isFirstItem={first} isLastItem={last} interactive={!!page.href}/>;
}
function BashDetails({item}) {
  return <ToolSections sections={toolDetailSections(item,'bash')}/>;
}
function StructuredToolDetails({item}) {
  return <ToolSections sections={toolDetailSections(item,'tool')}/>;
}
function CodeExecutionDetails({item}) {
  return <ToolSections sections={toolDetailSections(item,'code')}/>;
}
export function ToolRow({item,active,first,last,mobile,animateThoughtText}) {
  const [open,setOpen]=useState(false);
  const thought=item.kind==='thought'||item.kind==='assistant',page=!thought&&pageURL(item);
  const bash=!thought&&!page&&(item.toolName==='terminal'||item.toolName==='process');
  const code=!thought&&!page&&item.toolName==='execute_code';
  if(page){const pages=pageURLs(item);return pages.map((page,index)=><PageRow key={page.href||index} item={item} page={page} first={first&&index===0} last={last&&index===pages.length-1}/>);}
  if(thought)return <TimelineRow icon={<Icon name="History" customSize={18}/>} isFirstItem={first} isLastItem={last}><ThoughtText item={item} active={active} animateText={animateThoughtText}/></TimelineRow>;
  const icon=<Icon name={bash?'Terminal':toolGlyph(item)} customSize={18}/>;
  const label=<>{bash?'Bash':toolLabel(item)}{!bash&&item.subject&&<> · <span>{item.subject}</span></>}</>;
  if(mobile&&!toolDetailSections(item,bash?'bash':code?'code':'tool').length){
    return <TimelineRow icon={icon} header={label} isFirstItem={first} isLastItem={last}/>;
  }
  return <ToolHeader renderMode="TimelineGroup" icon={icon} text={label} isExpanded={open} isStreaming={item.pending} handleClick={()=>setOpen(value=>!value)} isFirstItemInGroup={first} isLastItemInGroup={last} isLastBlockOfMessage={last}>
    <ToolDetails isExpanded={open} renderContent={()=>bash?<BashDetails item={item}/>:code?<CodeExecutionDetails item={item}/>:item.detail||item.request?<StructuredToolDetails item={item}/>:<span className="text-muted">{item.pending?'正在运行…':'完成'}</span>}/>
  </ToolHeader>;
}
export function Thumbnails({files}) {
  const {onAction:bridge}=useContext(RendererEnvironment);
  const visible=files.filter(x=>x.thumbnail).slice(-10),track=useRef(null);
  useLayoutEffect(()=>{if(track.current)track.current.scrollLeft=track.current.scrollWidth;},[visible.map(x=>x.thumbnail).join()]);
  if(!visible.length)return null;
  return <div className="timeline-thumbnails"><div ref={track}>{visible.map(file=><button key={file.id} title={file.name} onClick={event=>{event.stopPropagation();bridge('file',file.id);}}><img src={file.thumbnail} alt={file.name}/></button>)}</div></div>;
}
export function Activity({items,active,files=[],locale,mobile=false}) {
  const blocks=items.filter(item=>!item.question&&!item.widget).map(item=>({id:item.id,type:item.kind==='thought'?'thinking':item.kind==='assistant'?'text':'tool_use',name:item.toolName,item}));
  if(!blocks.length)return null;
  // qJ + xk: an empty live thinking block has no inspectable activity yet.
  // Keep only the bottom status until actual thought text or a tool arrives.
  if(active&&blocks.every(block=>block.type==='thinking'&&!block.item.text?.trim()))return null;
  const intl=getIntl(locale),summary=activitySummaryData(items,active);
  const caption=summary.groups.length?summary.groups.map(({category,count})=>toolCategorySummary(intl,category,count)||intl.formatMessage({defaultMessage:count===1?'Used a tool':'Used {count} tools'},{count})).map((label,index)=>index?label.charAt(0).toLowerCase()+label.slice(1):label).join(', '):thoughtSummary(intl,summary.thoughts);
  return <section className="activity-group" data-activity-live={active?'true':'false'} aria-label={ui("思考过程")}><Timeline blocks={blocks} isStreaming={active} statusText={undefined} suppressWorkingStatus stepsDisplayText={caption} turnIsOver={!active} showSpark={false} childrenAfterTimeline={null} statusPillSummarySuffix={files.some(file=>file.thumbnail)?<Thumbnails files={files}/>:undefined} renderBlock={(block,index,context)=><ToolRow key={block.id} item={block.item} first={context.isFirstItem} last={context.isLastItem} active={active&&index===blocks.length-1} mobile={mobile}/>}/></section>;
}
