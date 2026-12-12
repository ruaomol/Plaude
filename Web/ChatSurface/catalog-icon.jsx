import React from 'react';
import {catalogIconIdentity,iconDrawings} from './catalog-icon-model.mjs';

// Independently drawn at a small icon scale: slightly irregular silhouettes,
// rounded ink and one quiet wash, without filters or remote resources.
export function CatalogFallbackIcon({entry,kind}){
 const{subject,tone}=catalogIconIdentity(entry,kind),paths=iconDrawings[subject];
 return <svg viewBox="0 0 64 64" className="catalog-fallback-drawing" data-icon-subject={subject} data-icon-tone={tone} aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path className="catalog-icon-wash" d={paths[0]} stroke="none"/>{paths.map((d,i)=><path key={i} d={d}/>)}</svg>;
}
