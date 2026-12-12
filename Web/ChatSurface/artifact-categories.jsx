import React,{useId} from 'react';
import {Icon} from '@desktop/ui';
import {ArtworkGrain} from '@desktop/artwork-grain';
// The shipped File/Slides/Palette glyphs and their type tints are original.
// The gated category host is absent from the signed snapshot. Backdrop paths,
// grain and 240:168 geometry below are reconstructed from the user's reference.
const category={docs:{icon:'File',tint:'blue',path:'M24 52C20 73 29 105 40 116C51 101 58 81 69 77C80 72 87 97 97 125C107 143 115 138 125 113C134 87 144 66 151 76C160 88 160 124 174 124C187 123 192 102 201 107C209 112 211 133 220 137'},slides:{icon:'Slides',tint:'orange',path:'M-10 69C26 55 76 53 130 48C154 46 160 48 153 53C130 68 54 72 27 86C17 93 23 99 42 97L147 83C172 80 188 85 193 96C205 121 175 122 147 125L65 134C53 135 45 143 56 146L174 145'},design:{icon:'Palette',tint:'violet',path:'M24 74L28 22L207 14L210 155M49 154L111 151L106 52L231 47'}};
export function ArtifactCategories({kinds=[],busy,onCreate}){
 const id=useId().replaceAll(':','');
 return <div className="artifact-categories">{kinds.filter(type=>category[type.id]).map(type=>{const spec=category[type.id],filter=id+'-'+type.id;return <button key={type.id} type="button" className={'artifact-category artifact-category-'+spec.tint} disabled={busy} onClick={()=>onCreate(type.id)}><span className="artifact-category-picture"><svg viewBox="0 0 240 168" fill="none" aria-hidden="true" className="artifact-category-drawing"><defs><ArtworkGrain id={filter} seed={13} warp={1.4} grain={1.65}/></defs><path d={spec.path} stroke="currentColor" strokeWidth="10" strokeLinecap="round" strokeLinejoin="round" opacity=".18" filter={'url(#'+filter+')'}/></svg><Icon name={spec.icon} customSize={40}/></span><span className="artifact-category-label">{type.title}</span></button>;})}</div>;
}
