// One document projection for ordinary, Code and Bot transcripts. The same
// message/editor components must inherit the same font scale and theme tokens.
export function applyTranscriptDocument(snapshot,doc=document.documentElement){
 doc.dataset.mode=snapshot.dark?'dark':'light';doc.style.colorScheme=snapshot.dark?'dark':'light';
 doc.style.setProperty('--transcript-bottom-inset',Math.max(0,snapshot.bottomInset||0)+'px');
 doc.style.setProperty('--transcript-dock-top-inset',Math.max(0,Math.min(snapshot.bottomInset||0,snapshot.dockTopInset||0))+'px');
 doc.dataset.surface=snapshot.mode==='code'&&!snapshot.backgroundTask?'code':'chat';
 if(snapshot.dotColor)doc.dataset.dot=snapshot.dotColor;else delete doc.dataset.dot;
 doc.dataset.provider='pi';
 doc.dataset.pane=snapshot.splitPane?'split':'single';
 doc.style.fontSize=(snapshot.textSize||16)+'px';doc.dataset.font=snapshot.font==='sans'?'sans':'default';
 doc.dataset.reducedMotion=snapshot.reducedMotion?'true':'false';doc.dataset.reduceMotion=doc.dataset.reducedMotion;
 doc.style.setProperty('--font-claude-response',({sans:'var(--font-anthropic-sans)',system:'var(--font-system)',mono:'var(--font-anthropic-mono)'})[snapshot.font]||'var(--font-anthropic-serif)');
}
