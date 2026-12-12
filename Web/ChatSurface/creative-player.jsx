import React,{useEffect,useLayoutEffect,useRef,useState} from 'react';
import {Button,Icon} from '@desktop/ui';
import {Slider} from '@desktop/slider';
import {creativeMedia,creativeText} from './creative-model.mjs';
import {formatInterfaceMessage} from './localization.mjs';
import {readPreviewAudio,previewAudioAtVolume,savePreviewAudio,togglePreviewAudio} from './creative-audio.mjs';

const seconds=value=>Number.isFinite(value)&&value>=0?value:0;
const timestamp=value=>{const total=Math.floor(seconds(value));return Math.floor(total/60)+':'+String(total%60).padStart(2,'0');};

// A changed film owns a fresh playback lifetime. Playback never survives a
// detail close, source change, hidden document or unmount.
export function CreativePlayer(props){
 const {entry}=props;
 const[audio,setAudio]=useState(()=>{try{return readPreviewAudio(window.localStorage);}catch{return readPreviewAudio(null);}});
 const changeAudio=next=>{setAudio(next);try{savePreviewAudio(window.localStorage,next);}catch{}};
 return entry?<Player key={entry.id+':'+(entry.detailVideo||entry.video)} {...props} audio={audio} onAudioChange={changeAudio}/>:null;
}

function Player({entry,locale='zh-CN',reduced=false,audio,onAudioChange}){
 const media=useRef(null),alive=useRef(false),attempt=useRef(0),hideTimer=useRef(null),interaction=useRef({focus:false,scrubbing:false});
 const[playing,setPlaying]=useState(false),[waiting,setWaiting]=useState(false),[failed,setFailed]=useState(false),[hasFrame,setHasFrame]=useState(false),[ready,setReady]=useState(false);
 const[position,setPosition]=useState(0),[duration,setDuration]=useState(seconds(entry.duration));
 const[buffered,setBuffered]=useState([]),[seekTarget,setSeekTarget]=useState(null),[controlsVisible,setControlsVisible]=useState(true),[volumeOpen,setVolumeOpen]=useState(false);
 const sound=entry.family==='mg',source=creativeMedia(entry.detailVideo||entry.video),poster=creativeMedia(entry.poster);
 const ui=(text,values)=>formatInterfaceMessage({defaultMessage:text},values,locale);
 const pause=()=>{attempt.current++;media.current?.pause();setPlaying(false);setWaiting(false);};
 const clearHide=()=>{clearTimeout(hideTimer.current);hideTimer.current=null;};
 const reveal=()=>{
  clearHide();setControlsVisible(true);
  if(!media.current?.paused&&!interaction.current.focus&&!interaction.current.scrubbing)hideTimer.current=setTimeout(()=>setControlsVisible(false),2000);
 };
 useEffect(()=>{if(!playing||waiting||failed){clearHide();setControlsVisible(true);}else reveal();return clearHide;},[playing,waiting,failed]);
 useLayoutEffect(()=>{if(media.current)media.current.volume=audio.volume;},[audio.volume]);
 useEffect(()=>{
  alive.current=true;
  const video=media.current;
  const hidden=()=>{if(document.hidden)pause();};
  document.addEventListener('visibilitychange',hidden);
  return()=>{alive.current=false;attempt.current++;clearHide();video?.pause();document.removeEventListener('visibilitychange',hidden);};
 },[]);
 const sync=video=>{
  const next=seconds(video.duration);
  if(next>0)setDuration(next);
  setPosition(seconds(video.currentTime));
 };
 const syncBuffer=video=>{
  const length=seconds(video.duration);if(!length){setBuffered([]);return;}
  const ranges=[];
  for(let i=0;i<video.buffered.length;i++)ranges.push({start:Math.max(0,video.buffered.start(i))/length,end:Math.min(length,video.buffered.end(i))/length});
  setBuffered(ranges);
 };
 const play=()=>{
  const video=media.current;
  if(!video||!source||document.hidden)return;
  const current=++attempt.current;
  setFailed(false);setWaiting(true);
  try{
   video.volume=audio.volume;
   if(video.ended)video.currentTime=0;
   const pending=video.play();
   pending?.catch(()=>{if(alive.current&&attempt.current===current){setPlaying(false);setWaiting(false);setFailed(true);}});
  }catch{
   if(alive.current&&attempt.current===current){setPlaying(false);setWaiting(false);setFailed(true);}
  }
 };
 const toggle=()=>{const video=media.current;if(video){if(waiting||!video.paused)pause();else play();}};
 const seek=value=>{
  const video=media.current;if(!video||!ready||failed)return;
  const next=Math.min(duration,Math.max(0,Number(value)));
  if(!Number.isFinite(next))return;
  try{video.currentTime=next;setPosition(next);}catch{setFailed(true);pause();}
 };
 const previewSeek=(value,details)=>{
  if(details?.isCanceled)return;
  const target=Number(Array.isArray(value)?value[0]:value);if(!Number.isFinite(target))return;
  interaction.current.scrubbing=true;clearHide();setControlsVisible(true);
  setSeekTarget(Math.min(duration,Math.max(0,target)));
 };
 const commitSeek=value=>{seek(Array.isArray(value)?value[0]:value);interaction.current.scrubbing=false;setSeekTarget(null);reveal();};
 const cancelSeek=()=>{interaction.current.scrubbing=false;setSeekTarget(null);reveal();};
 const replay=()=>{const video=media.current;if(!video)return;try{video.currentTime=0;setPosition(0);play();}catch{setFailed(true);pause();}};
 const retry=()=>{
  const video=media.current;if(!video)return;
  attempt.current++;setFailed(false);setHasFrame(false);setReady(false);setPosition(0);setBuffered([]);setSeekTarget(null);
  video.load();play();
 };
 const active=playing||waiting,playLabel=ui(active?'暂停':'播放');
 const keyDown=event=>{
  // Buttons and the scrubber retain their own native keyboard handling. Space
  // controls playback only when this player itself has keyboard focus.
  if(event.target!==event.currentTarget||event.altKey||event.ctrlKey||event.metaKey)return;
  if(event.key===' '){event.preventDefault();if(!event.repeat){if(failed)retry();else toggle();}}
  else if(event.key==='ArrowLeft'||event.key==='ArrowRight'){event.preventDefault();seek(position+(event.key==='ArrowRight'?5:-5));}
  else if(sound&&event.key.toLowerCase()==='m'){event.preventDefault();if(!event.repeat)onAudioChange(togglePreviewAudio(audio));}
  reveal();
 };
 const shownPosition=seekTarget??position;
 return <section className="creative-player" role="group" tabIndex={0} aria-label={ui('视频预览')+' · '+creativeText(entry.title,locale)} aria-keyshortcuts={'Space ArrowLeft ArrowRight'+(sound?' M':'')} onKeyDown={keyDown} data-reduced={reduced||undefined} data-controls-visible={controlsVisible||undefined}
  onPointerMove={reveal} onPointerEnter={reveal} onPointerLeave={reveal}
  onFocusCapture={()=>{interaction.current.focus=true;reveal();}} onBlurCapture={event=>{if(!event.currentTarget.contains(event.relatedTarget)){interaction.current.focus=false;setVolumeOpen(false);reveal();}}}>
  <div className="creative-player-stage" data-has-frame={hasFrame||undefined}>
   <img className="creative-player-poster" src={poster} alt="" decoding="async"/>
   <video ref={media} className="creative-player-video" src={source} poster={poster} playsInline preload="metadata" muted={!sound||audio.muted}
    onLoadedMetadata={event=>{setReady(true);sync(event.currentTarget);syncBuffer(event.currentTarget);}}
    onDurationChange={event=>{sync(event.currentTarget);syncBuffer(event.currentTarget);}}
    onProgress={event=>syncBuffer(event.currentTarget)}
    onPlaying={event=>{if(!event.currentTarget.paused&&!document.hidden){setPlaying(true);setWaiting(false);setHasFrame(true);}}}
    onPause={()=>{setPlaying(false);setWaiting(false);}}
    onWaiting={event=>{if(!event.currentTarget.paused)setWaiting(true);}}
    onCanPlay={event=>{if(event.currentTarget.paused)setWaiting(false);}}
    onSeeked={event=>{sync(event.currentTarget);syncBuffer(event.currentTarget);if(event.currentTarget.readyState>=2)setHasFrame(true);}}
    onTimeUpdate={event=>sync(event.currentTarget)}
    onEnded={event=>{setPlaying(false);setWaiting(false);sync(event.currentTarget);}}
    onError={()=>{attempt.current++;setFailed(true);setPlaying(false);setWaiting(false);setHasFrame(false);}}/>
   {!hasFrame&&!failed&&!waiting&&<div className="creative-player-start"><Button iconOnly size="lg" variant="secondary" icon={<Icon name="PlayFilled" size="lg"/>} aria-label={ui('播放')} title={ui('播放')} onClick={play}/></div>}
   {waiting&&<span className="creative-player-wait" role="status" aria-label={ui('正在加载视频')}><Icon name="Spinner" size="md"/></span>}
  </div>
  <div className="creative-player-controls">
   <div className="creative-player-timeline" data-scrubbing={seekTarget!==null||undefined} onPointerCancelCapture={cancelSeek}>
    <div className="creative-player-buffer" aria-hidden="true">{buffered.map((range,index)=><span key={index} style={{left:(range.start*100)+'%',width:((range.end-range.start)*100)+'%'}}/>)}</div>
    <Slider className="creative-player-scrub" size="sm" min={0} max={duration||1} step={.01} largeStep={5} value={Math.min(shownPosition,duration||1)} disabled={!ready||failed} aria-label={ui('播放进度')} getAriaValueText={value=>timestamp(value)+' / '+timestamp(duration)} onValueChange={previewSeek} onValueCommitted={commitSeek}/>
    {seekTarget!==null&&<span className="creative-player-seek-time" aria-hidden="true" style={{left:Math.min(96,Math.max(4,100*seekTarget/(duration||1)))+'%'}}>{timestamp(seekTarget)}</span>}
   </div>
   <div className="creative-player-toolbar">
   <Button iconOnly variant="ghost" size="sm" icon={<Icon name={active?'Pause':'Play'} size="sm"/>} aria-label={playLabel} title={playLabel} disabled={failed} onClick={toggle}/>
   <Button iconOnly variant="ghost" size="sm" icon={<Icon name="ArrowCounterClockwise" size="sm"/>} aria-label={ui('重播')} title={ui('重播')} disabled={!ready||failed} onClick={replay}/>
   <span className="creative-player-time" aria-hidden="true">{timestamp(shownPosition)}<span className="creative-player-time-separator"> / </span>{timestamp(duration)}</span>
   {sound&&<div className="creative-player-audio" data-open={volumeOpen||undefined} onPointerEnter={()=>setVolumeOpen(true)} onPointerLeave={event=>{if(!event.currentTarget.contains(document.activeElement))setVolumeOpen(false);}} onFocusCapture={()=>setVolumeOpen(true)} onBlurCapture={event=>{if(!event.currentTarget.contains(event.relatedTarget))setVolumeOpen(false);}}>
    <Button iconOnly variant="ghost" size="sm" className={'creative-player-sound'+(audio.muted?' is-muted':'')} icon={<Icon name="Speaker" size="sm"/>} aria-label={ui(audio.muted?'开启声音':'关闭声音')} aria-pressed={!audio.muted} title={ui(audio.muted?'开启声音':'关闭声音')} onClick={()=>onAudioChange(togglePreviewAudio(audio))}/>
    <div className="creative-player-volume-disclosure" aria-hidden={!volumeOpen}><Slider className="creative-player-volume" size="sm" tabIndex={volumeOpen?0:-1} min={0} max={1} step={.01} largeStep={.1} value={audio.muted?0:audio.volume} aria-label={ui('音量')} getAriaValueText={value=>Math.round(value*100)+'%'} onValueChange={value=>onAudioChange(previewAudioAtVolume(audio,Array.isArray(value)?value[0]:value))}/></div>
   </div>}
   </div>
  </div>
  {failed&&<div className="creative-player-failure" role="alert"><span>{ui('视频加载失败')}</span><Button variant="ghost" size="sm" onClick={retry}>{ui('重试')}</Button></div>}
 </section>;
}
