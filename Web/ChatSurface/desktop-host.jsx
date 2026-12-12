import React,{createContext,useCallback,useContext,useId,useMemo,useState} from 'react';
import * as ReactDOM from 'react-dom';
import * as JSX from 'react/jsx-runtime';
import {useIntl as useSidebarIntl} from './sidebar-host.jsx';
import {formatDesktopMessage,createDesktopIntl} from './desktop-message.mjs';
export const useIntl=()=>createDesktopIntl(useSidebarIntl());
export const reactFactory=()=>React,jsxRuntime=JSX,reactDOM=ReactDOM;
export const featureOff=()=>false,inertTelemetry=()=>{},noMobileSheets=()=>Promise.resolve(null);
export const featureOn=()=>true;
export const loadLocal=load=>load();
export const nativeLogger={debug:()=>{},info:()=>{},warn:()=>{},error:()=>{},__errorMarked:()=>{},startGroup:()=>()=>{}};
export function nativeModuleScope(_scope,body){return body();}
export function nativeProtectedCall(fn){return(...args)=>{try{return fn(...args);}catch{return undefined;}};}
export const nativeTelemetryRecorder={addAction:()=>{},addError:()=>{},getUser:()=>undefined,getInternalContext:()=>undefined};
export const useNativePaintReady=({ready=true})=>ready;
export const nativeArtifactMenuDescriptor={id:'artifact_menu',tier:'T1',load:async()=>({})};
export const useNativeDate=()=>{const date=new Date();date.setHours(0,0,0,0);return date;};
export const useNativePageBand=()=> 'compact';
export const useNativeArtifactOwners=()=>()=>undefined;
export const useNativeArtifactBanners=(_promo,banner)=>({shownTopBanner:banner,contested:false,promoShown:false});
export const nativeArtifactAnchor=()=>({Anchor:'button',anchorProps:{type:'button',style:{border:0,background:'transparent',padding:0,cursor:'pointer'}}});
export const useNativeArtifactLink=()=>({linkProps:{},opens:()=>false,isFrameOn:false});
export function NativeArtifactThumbnail({item}){return item.nativeCover;}
export function nativeArtifactMenu(item,{contextMenuTrigger}={}){
 if(contextMenuTrigger)return contextMenuTrigger;
 return item.nativeMenu?.();
}
export const useNativeConfiguration=()=>({applicationType:'plaude-native'});
export const DesktopCopyContext=createContext({});
export const useCodeSectionCopy=()=>useContext(DesktopCopyContext);
export const NativeInputHost=()=>null; // WebKit owns text input; no Electron emoji enhancer.
export function FormattedMessage({values,children,...message}){const chunks=formatDesktopMessage(useIntl(),message,values);return typeof children==='function'?children(chunks):React.createElement(React.Fragment,null,chunks);}
export const NativeDesktop=createContext({snapshot:{},action:()=>{}});
export const nativeArtifactStarterScope='local-pi-artifacts';
export function useNativeArtifactStarterAvailability(){return !useContext(NativeDesktop).snapshot.busy;}
export const useNativeArtifactConnections=()=>[];
export function useNativeArtifactDraftStarter(){
 const{action}=useContext(NativeDesktop);
 return useCallback(async({prompt})=>action('artifactPrompt',prompt),[action]);
}
export function useNativeArtifactCreation(){
 const{snapshot,action}=useContext(NativeDesktop);
 return {kind:'choices',items:(snapshot.artifactKinds||[]).map(kind=>({label:kind.title,icon:kind.icon,onSelect:()=>action('artifactCreate',kind.id),disabled:!!snapshot.busy}))};
}
// Native AppStore is authoritative. Original renderers read this projection;
// every preference edit goes back through the scoped native action bridge.
let lastRailState;
export function useNativeRailStore(selector=value=>value){
  const {snapshot,action}=useContext(NativeDesktop),prefs=snapshot.railPreferences||{};
  const state=useMemo(()=>({hidden:prefs.hidden||[],order:prefs.order||[],startsOpen:prefs.startsOpen||{},foldsBySession:prefs.foldsBySession||{},
    setOpen:(scope,section,open)=>action('railPreference',{kind:'open',scope,section,open}),
    setOpenByHand:(scope,section,open)=>action('railPreference',{kind:'open',scope,section,open,byHand:true}),
    setAllOpen:(scope,open)=>action('railPreference',{kind:'all',scope,open}),
    setHidden:(section,hidden)=>action('railPreference',{kind:'hidden',section,hidden}),
    setOrder:order=>action('railPreference',{kind:'order',order}),
    resetSections:scope=>action('railPreference',{kind:'reset',scope}),
  }),[prefs,action]);
  lastRailState=state;return selector(state);
}
useNativeRailStore.getState=()=>lastRailState;
export const useInertTelemetry=()=>({track:()=>{}}),NativeOrigin={FirstParty:'first-party'};
export const useProgressTone=()=> 'clay';
const progressMemory=new Map();
export function useNativeProgressEvents(session,initial){const id=useId(),key=session+':'+id;const[value,setValue]=useState(()=>progressMemory.has(key)?progressMemory.get(key):initial());return[value,useCallback(next=>setValue(previous=>{const value=typeof next==='function'?next(previous):next;progressMemory.set(key,value);return value;}),[key])];}

// Customization controls use the original desktop page presentation.
export const useNativeCustomizationPage=()=>true;
export const useNativeCustomizationToolbar=()=>null;
export const useNativeCustomizationSize=()=>undefined;

export const nativeCustomizationPromoItems=items=>items.map(item=>({card:{placement:'looseSkill',item},have:false}));
export const nativeCustomizationPromoArt=value=>value;
export const NativeCustomizationPromoControl=({deps})=>deps.nativeControl;
export const NativeCustomizationPromoArtwork=({name})=>React.isValidElement(name)?name:<img src={name} width={128} height={128} alt=""/>;

// Native catalogue data is supplied as slots to the original directory cards.
export const NativeCatalogIcon=({server,nativeIcon,tileSize,large})=>{const node=server?.nativeIcon??nativeIcon;return React.isValidElement(node)?React.cloneElement(node,{size:tileSize??(large?48:40)}):node??null;};
export const nativeConnectorPresentation=()=>({status:null});
export const nativeNoPluginProjection=()=>undefined;
export const NativeCatalogConnectorControl=({directoryUuid})=>useContext(NativeDesktop).catalogControl?.(directoryUuid)??null;
export const NativeCatalogCarouselIcon=props=>NativeCatalogIcon(props);

export const nativeNoTrust=()=>null;
export const nativeCatalogIdentity=()=>({kind:'native'});
export const nativeCatalogByline=server=>[{kind:'text',text:server.author?.name||'Pi'}];
export const NativeCatalogPassThrough=({children})=>children;
