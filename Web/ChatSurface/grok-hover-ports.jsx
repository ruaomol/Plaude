import React from 'react';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {getInterfaceLocale} from './localization.mjs';
import {useGrokIntl,GrokMessage} from './grok-bot-ui-ports.jsx';

// Only the four strings used by the original hover card are adapted here.
// Other Grok declarations continue through the existing locale adapter.
const catalog={
 'zh-CN':{'dFX5dn':'草稿','+52YnJ':'暂无消息',ZzZyTW:'{0} 的会话预览'},
 'en-US':{'dFX5dn':'Draft','+52YnJ':'No messages yet',ZzZyTW:'Conversation preview for {0}'},
 'ja-JP':{'dFX5dn':'下書き','+52YnJ':'メッセージはまだありません',ZzZyTW:'{0} の会話プレビュー'},
};
const text=(id,values={})=>id==='fZI5Tx'?String(values.awaitingReason||''):(catalog[getInterfaceLocale()]||catalog['zh-CN'])[id]?.replace(/\{([^}]+)\}/g,(_,key)=>String(values[key]??''));
export function useGrokHoverIntl(){const original=useGrokIntl();return {_:(descriptor,values)=>{const id=typeof descriptor==='string'?descriptor:descriptor.id;return text(id,values||descriptor.values)||original._(typeof descriptor==='string'?{id:descriptor}:descriptor);}};}
export function GrokHoverMessage({id,values}){return text(id,values)??<GrokMessage id={id}/>;}

export function nativeHoverMode(agent,isHostReachable){return agent?.isWorking||agent?.working?'working':'idle';}
export function nativeHoverStatus(agent,mode){return {marker:agent?.marker??(agent?.awaitingUserResponse?'blocked':agent?.unread?'unread':null),isWorking:mode==='working',isTyping:!!agent?.isTyping};}
export function nativeAwaitingReason(value){return typeof value==='string'?value:String(value?.nativeText||value?.text||'');}
export function NativeRailPreviewAvatar({agent,size='xs'}){
 const pixels={xs:16,sm:22,md:28,lg:36,xl:72}[size]||16;
 return <span className="grok-hover-avatar" style={{display:'inline-flex',width:pixels,height:pixels,flex:'none'}}>{agent?.isGroup?<BotGroupAvatar members={agent.members||[]} state="idle" reduced className="grok-hover-static-avatar"/>:<BotAvatar shape={agent?.avatarShape} state="idle" reduced paused framing="compact" enter={false} className="grok-hover-static-avatar"/>}</span>;
}

// Lf keeps the original intent timers and controlled callback. The parent
// renders Evt in its native read-only child surface; no clipped DOM popup or
// independent message store is mounted in the narrow sidebar document.
export function NativePreviewContent(){return null;}
