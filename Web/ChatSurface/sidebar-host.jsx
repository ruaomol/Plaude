import React from 'react';
import {getIntl,getInterfaceLocale,subscribeLocale} from './localization.mjs';
// Host-only bindings for the original sidebar renderer. Typography, controls,
// overflow masks, inline rename and keyboard handling stay in the source slice.
export const useIntl=()=>getIntl(React.useSyncExternalStore(subscribeLocale,getInterfaceLocale,getInterfaceLocale));
export function mergeRefs(...refs){return node=>{const cleanups=refs.map(ref=>typeof ref==='function'?ref(node):ref?((ref.current=node),undefined):undefined);return()=>cleanups.forEach((cleanup,index)=>typeof cleanup==='function'?cleanup():typeof refs[index]==='function'?refs[index](null):refs[index]&&(refs[index].current=null));};}
export function useStableCallback(callback){const ref=React.useRef(callback);React.useLayoutEffect(()=>{ref.current=callback;});return React.useCallback((...args)=>ref.current?.(...args),[]);}
// Electron-specific input service is supplied by WebKit's native text system.
export const NativeInputHost=()=>null;
export const ownerWindow=node=>node?.ownerDocument?.defaultView??window;
export const inlineSide=(side,direction)=>side==='inline-end'?(direction==='rtl'?'left':'right'):side==='inline-start'?(direction==='rtl'?'right':'left'):side;
export const navigationClasses='static-composer-boot-fade';
