import React from 'react';
import {jsx,jsxs,Fragment} from 'react/jsx-runtime';
import {Hl as ReferenceIcon} from '@reference/sidebar-ui';
export {jsx,jsxs,Fragment};
export {za as cx} from '@reference/vendor';
export {xd as mergeClasses} from '@reference/sidebar-ui';
export {Dn as ArtifactType} from '@reference/artifact-types';
export {q as CardOpenButton,G as FileSubtitle,J as Separator,K as FileTitle,Y as cardState} from '@reference/prose';
export function Icon({name,size='md',customSize,animated=true,...props}) {
  name=({Terminal:'CommandLine',ArrowBendUpLeft:'ArrowReturn'})[name]||name;
  return <ReferenceIcon {...props} name={name} size={typeof size==='number'?undefined:size} customSize={customSize??(typeof size==='number'?size:undefined)} animated={animated}/>;
}
export {Rt as glyphForExtension} from '@reference/file-glyphs';
// c6a73f447-C7KgHNVc.js: exact shared paper material declarations.
export const sheetMaterial = 'bg-gray-50 border-alpha-2 dark:bg-gray-800';
export const sheetRounding = 'rounded border-0.5 inset-shadow-[0.5px_1px_0] inset-shadow-white/95 inset-ring inset-ring-white/40 [--sheet-card-lit:0.55] dark:inset-shadow-white/15 dark:inset-ring-white/5 dark:[--sheet-card-lit:0.08]';
