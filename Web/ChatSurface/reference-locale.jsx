import React,{useSyncExternalStore,useCallback} from 'react';
import {rd as LabelsContext} from '@reference/sidebar-ui';
import {resolveCDSLabel,subscribeLocale,getInterfaceLocale} from './localization.mjs';
// Keep the original CDS label context. Dialog internals, hidden accessibility
// labels and tooltips receive the same locale as message-level renderers.
export function ReferenceLocale({children}){const locale=useSyncExternalStore(subscribeLocale,getInterfaceLocale,getInterfaceLocale);const labels=useCallback((key,fallback,values)=>resolveCDSLabel(key,fallback,values,locale),[locale]);return <LabelsContext.Provider value={labels}>{children}</LabelsContext.Provider>;}
