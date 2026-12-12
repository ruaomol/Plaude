import React,{useState} from 'react';
import {tu as UIProvider} from '@reference/sidebar-ui';
import {ShortcutsModal} from '@reference/shortcut-modal';
import {ShortcutsRegion} from '@reference/shortcuts';
import {LanguageDocument} from './language-document.jsx';
import {ui} from './localization.mjs';
const body={Component:ShortcutsRegion,handle:{id:'keyboard-shortcuts',resident:true,onSettled:()=>()=>{}}};
function ShortcutDocument({snapshot,bridge}){
 const[open,setOpen]=useState(true);
 return <UIProvider density="comfortable" mode={snapshot.dark?'dark':'light'} className="contents"><ShortcutsModal open={open} onClose={()=>setOpen(false)} onCloseComplete={()=>bridge('accountClose','')} className="h-[760px]" header={{showClose:true}} title={ui('键盘快捷键')} body={body} bodyProps={{isEpitaxyRoute:false}}/></UIProvider>;
}
export function AccountDocument({snapshot,bridge}){
 if(snapshot.document==='language')return <LanguageDocument snapshot={snapshot} bridge={bridge}/>;
 if(snapshot.document==='shortcuts')return <ShortcutDocument snapshot={snapshot} bridge={bridge}/>;
 return null;
}
