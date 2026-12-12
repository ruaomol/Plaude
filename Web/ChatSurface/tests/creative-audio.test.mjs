import test from 'node:test';
import assert from 'node:assert/strict';
import {readPreviewAudio,savePreviewAudio,previewAudioAtVolume,togglePreviewAudio} from '../creative-audio.mjs';
test('preview starts quietly and survives absent or invalid preference storage',()=>{
 for(const raw of [null,'bad','{}','{"volume":1.5,"muted":false}','{"volume":0,"muted":false}'])assert.deepEqual(readPreviewAudio({getItem:()=>raw}),{volume:.2,muted:false});
 assert.deepEqual(readPreviewAudio(null),{volume:.2,muted:false});
});
test('silent slider retains the last audible level for unmute and new films',()=>{
 let stored;const storage={getItem:()=>stored,setItem:(_,value)=>{stored=value;}};
 const quiet=previewAudioAtVolume(readPreviewAudio(storage),.08);
 const muted=previewAudioAtVolume(quiet,0);savePreviewAudio(storage,muted);
 assert.deepEqual(readPreviewAudio(storage),{volume:.08,muted:true});
 assert.deepEqual(togglePreviewAudio(readPreviewAudio(storage)),{volume:.08,muted:false});
 assert.deepEqual(togglePreviewAudio(togglePreviewAudio(quiet)),quiet);
 assert.deepEqual(previewAudioAtVolume(muted,.35),{volume:.35,muted:false});
 assert.equal(previewAudioAtVolume(muted,NaN),muted);
});
