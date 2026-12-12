import React,{createContext,useContext,useState,useSyncExternalStore,useCallback} from 'react';
import {Ko as Menu,Wl as Tooltip,Icon} from '@decision/ui';
import {ui} from './localization.mjs';
export const workspaceFeatureOff=()=>false;
export const NativeWorkspace=createContext({selectedPath:'',onAction:()=>{}});
export const useWorkspaceSelector=selector=>selector({fileView:{path:useContext(NativeWorkspace).selectedPath}});
export const useNativePaneStore=()=>null;
export const scheduleNativeFocus=(_element,callback)=>requestAnimationFrame(callback);
export const preventContextMenu=event=>event.preventDefault();
export function createFileSelection(){
 let selected=new Map(),anchor,revision=0;const listeners=new Set();
 const notify=()=>{revision++;listeners.forEach(listener=>listener());};
 const state={get selected(){return selected;},get anchor(){return anchor;},toggle(entry){selected=new Map(selected);selected.has(entry.absPath)?selected.delete(entry.absPath):selected.set(entry.absPath,entry);anchor=entry.absPath;notify();},selectOnly(entry){selected=new Map([[entry.absPath,entry]]);anchor=entry.absPath;notify();},moveAnchor(path){anchor=path;},clear(){selected=new Map();notify();},reorder(indexOf){selected=new Map([...selected].sort((a,b)=>indexOf(a[0])-indexOf(b[0])));notify();}};
 return {getState:()=>state,subscribe:listener=>{listeners.add(listener);return()=>listeners.delete(listener);},getSnapshot:()=>revision,setEntries(entries){selected=new Map(entries.map(entry=>[entry.absPath,entry]));notify();}};
}
export const FileSelectionContext=createContext(null);
export function useFileSelected(path,enabled){const {store}=useContext(FileSelectionContext);useSyncExternalStore(store.subscribe,store.getSnapshot,store.getSnapshot);return enabled&&store.getState().selected.has(path);}
export function isFileSelected(store,path,enabled){return enabled&&store.getState().selected.has(path);}
export function selectFileRange(store,nav,index,from){const anchor=nav.indexOfKey(store.getState().anchor),start=anchor<0?from:anchor;store.setEntries(Array.from({length:Math.abs(index-start)+1},(_,i)=>nav.entryAt(Math.min(index,start)+i)).filter(Boolean));}
export function selectAllFiles(store,nav){store.setEntries(Array.from({length:nav.count},(_,i)=>nav.entryAt(i)).filter(Boolean));}
export const nativeFileDrag=(event,_store,_attach,paths)=>{event.dataTransfer?.setData('text/uri-list',paths.map(path=>'file://'+encodeURI(path)).join('\n'));};
export const useFileAvailability=()=>({gone:false,beforeOpen:()=>{}});
export function useContextOpen(beforeOpen){const[open,setOpen]=useState(false);return {open,onOpenChange:value=>{if(value)beforeOpen();setOpen(value);}};}
export function useNativeFileMenu(path){const {onAction}=useContext(NativeWorkspace);return {items:[{label:ui('打开文件'),onSelect:()=>onAction('open',path)},{label:ui('在访达中显示'),onSelect:()=>onAction('reveal',path)},{label:ui('复制路径'),onSelect:()=>onAction('copy',path)}],extraSections:[]};}
export function NativeFileMenu(entries){const {onAction}=useContext(NativeWorkspace);return [{label:ui('复制路径'),onSelect:()=>onAction('copy',entries.map(entry=>entry.absPath).join('\n'))}];}
export function NativeSelectionMenu(path,enabled){const {store}=useContext(FileSelectionContext);useSyncExternalStore(store.subscribe,store.getSnapshot,store.getSnapshot);const selected=store.getState().selected;return enabled&&selected.has(path)&&selected.size>1?[...selected.values()]:undefined;}
export function FileRowTooltip({name,detail,children,suppressed}){return <Tooltip content={name} detail={detail} disabled={suppressed}>{children}</Tooltip>;}
export const useInertTelemetry=()=>({track:()=>{}});
export const useNativeProgressAction=()=>()=>{};
export const NativeOrigin={FirstParty:'first-party'},NativeAttachmentKinds={ProgressItem:'progress'};
export const useProgressTone=()=> 'clay';
export const ProgressKnob=({size})=><span className="workspace-progress-knob" style={{width:size,height:size}}/>;
// Host session memory replaces the original app store. The progress renderer
// retains its completed-item folding, reveal nonce, rail growth and knob motion.
const progressMemory=new Map();
export function useNativeProgressEvents(session,initial){const key=React.useId(),valueKey=session+':'+key;const[value,setValue]=useState(()=>progressMemory.has(valueKey)?progressMemory.get(valueKey):initial());return [value,useCallback(next=>setValue(previous=>{const value=typeof next==='function'?next(previous):next;progressMemory.set(valueKey,value);return value;}),[valueKey])];}

export {NativeEmptyArtwork} from './workspace-artwork.jsx';
