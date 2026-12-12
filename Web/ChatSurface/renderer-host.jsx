import React,{createContext,useContext,useEffect,useState} from 'react';
import {useIntl as useBasicIntl,useStableCallback} from './sidebar-host.jsx';
import {safeLink} from './model.mjs';
export {useStableCallback};
export const RendererEnvironment=createContext({dark:false,reduced:false,onAction:()=>{}});
export const StreamMetricsContext=createContext(undefined);
export const noop=()=>{};
export const identity=value=>value;
export const subscribeNoop=()=>noop;
export const featureOff=()=>false;
export const featureParameter=(_gate,_key,fallback)=>fallback;
export const unicodeRegex=()=>true;
export const unusedClass='',unusedStyle=undefined;
export const loadModule=load=>load();
export const runTask=(_metadata,task)=>task();
export const safeHref=href=>safeLink(href);
export const assert=(value,message)=>{if(!value)throw Error(message);};
export function reportError(error){console.error('Reference renderer:',error);}
export const useMotionPreference=()=>({shouldReduceMotion:useContext(RendererEnvironment).reduced});
export const useColorMode=()=>useContext(RendererEnvironment).dark?'dark':'light';
export const useEffectiveStreaming=streaming=>!useContext(RendererEnvironment).reduced&&streaming;
export const useComputedFlag=compute=>compute();
export const resizeObserverFor=node=>node.ownerDocument.defaultView.ResizeObserver;
export const inPageHighlightEngine=()=>({engine:'inpage',host:null,cause:null});
// WebKit supplies clipboard/navigation. The source Copy button keeps its Check
// state and its original hover, focus and backdrop treatment.
export function useNativeClipboard(){
  const {onAction}=useContext(RendererEnvironment),[didCopy,setCopied]=useState(false);
  useEffect(()=>{if(!didCopy)return;const id=setTimeout(()=>setCopied(false),1500);return()=>clearTimeout(id);},[didCopy]);
  return {didCopy,copyToClipboard:text=>{onAction('copyText',text);setCopied(true);}};
}
export function IntlMessage({defaultMessage,id,values={}}){return useRendererIntl().formatMessage({defaultMessage,id},values);}
export function TableText({text}){return <pre className="whitespace-pre-wrap">{text}</pre>;}
export const UnsupportedMermaid=()=>null; // Original code fallback remains active.
export {$i as TimelineSpark} from '@reference/sidebar-ui';
export const useRendererIntl=useBasicIntl;
export {useRendererIntl as useIntl};

export const unusedDeletionSuffix=()=>()=>'';
export const nativeFullscreenStore={getState:()=>({isFullscreen:false})};
const nativePlace=Object.freeze({take:()=>{},refuses:()=>false});
export const useNativeApprovalPlace=()=>nativePlace;
export const TranscriptRowContext=createContext(null);
export function TranscriptRow({message}){const render=useContext(TranscriptRowContext);return render?.(message)||null;}
export const NoToolIsolation=()=>null;
export {NativeShortcutBody} from './shortcut-body.jsx';
export const nativeShortcutBindings=Object.freeze({});
export {Sn as toggleSelection} from '@reference/selection';
export {sd as plainQuestionText} from '@reference/question-text';
export {NativeQuestionPreview,NativeQuestionPreviewDialog} from './question-preview.jsx';
export {X as nativeMessageSize,Z as nativeQueueLayout} from '@reference/message-utils';
export {NativeStatusSpark} from './status-spark.jsx';
// Restore focus to the actual originating card when a native preview closes.
let artifactTrigger;
export const artifactTriggerStore={getState:()=>({setTriggerElement:element=>{artifactTrigger=element;}})};
if(typeof window!=='undefined')window.addEventListener('focus',()=>{if(artifactTrigger?.isConnected){artifactTrigger.focus({preventScroll:true});artifactTrigger=undefined;}});

export {Lt as NativeFileGlyph} from '@reference/file-glyphs';

export {Rt as nativeGlyphForExtension} from '@reference/file-glyphs';

// Pi files do not have a Claude working-document materializer identity.
export const nativeWorkingDocumentTitle=()=>undefined;

export {Qm as nativeMarkSchedule} from '@reference/mark-schedule';
