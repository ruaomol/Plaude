import React from 'react';
import {getInterfaceLocale,subscribeLocale,ui} from './localization.mjs';
import {Icon} from './reference-compat.jsx';

// Only primitive host services for the original Grok rail item. Roster,
// selection, native menus and all real work still belong to AppStore.
const messages={IoGjXZ:'未读',fAUSZy:'需要关注',b4itZn:'正在处理',V8a0q9:'主要同事'};
export function useRailIntl(){
 const locale=React.useSyncExternalStore(subscribeLocale,getInterfaceLocale,getInterfaceLocale);
 return React.useMemo(()=>({_ : descriptor=>ui(messages[descriptor.id]||descriptor.id)}),[locale]);
}
export function RailIcon({name}){return <Icon name={name==='star'?'Star':name} customSize={10}/>;}
export function RailStatus({status}){return <span className="bot-rail-status" data-status={status}/>;}
export function RailProgress({size}){return <span className="bot-rail-progress" style={{width:size,height:size}}/>;}
export function RailActivity({className,children}){return <span className={className}>{children}</span>;}
