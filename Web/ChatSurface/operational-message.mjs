const origins = new Set(['group_create', 'voice_work', 'collaboration']);

// Only the native origin can distinguish a dispatched prompt from human prose.
export function operationalMessageOrigin(item) {
 const origin = item?.botOperationalOrigin;
 if(!origins.has(origin)||item.botIncoming===true)return undefined;
 if(item.kind==='user'||item.kind==='message'&&(item.human===true||item.nativeEventKind==='message.user'))return origin;
 return undefined;
}
