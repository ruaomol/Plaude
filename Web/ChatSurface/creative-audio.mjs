const key='plaude.creative-preview.audio.v1';
export const defaultPreviewAudio=Object.freeze({volume:.2,muted:false});
export function readPreviewAudio(storage){
 try{
  const audio=JSON.parse(storage.getItem(key));
  if(typeof audio?.volume==='number'&&Number.isFinite(audio.volume)&&audio.volume>0&&audio.volume<=1&&typeof audio.muted==='boolean')return audio;
 }catch{}
 return {...defaultPreviewAudio};
}
export function previewAudioAtVolume(audio,value){
 const volume=Number(value);
 if(!Number.isFinite(volume))return audio;
 const bounded=Math.min(1,Math.max(0,volume));
 return {volume:bounded>0?bounded:audio.volume,muted:bounded===0};
}
export function togglePreviewAudio(audio){return {...audio,muted:!audio.muted};}
export function savePreviewAudio(storage,audio){try{storage.setItem(key,JSON.stringify(audio));}catch{}}
