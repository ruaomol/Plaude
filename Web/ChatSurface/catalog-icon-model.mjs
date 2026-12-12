import artwork from '../../Resources/Icons/catalog-handdrawn.json' with {type:'json'};

// The same small vector set and subject rules are used by WebKit and native
// skill details. A local install path must never determine a skill's artwork.
export const iconSubjects=artwork.subjects;
export const iconDrawings=artwork.drawings;
const serviceRules=artwork.serviceRules.map(({subject,pattern})=>[subject,new RegExp(pattern)]);
const skillRules=artwork.skillRules.map(({subject,pattern})=>[subject,new RegExp(pattern)]);
export function skillArtworkName(name=''){
 return String(name).toLowerCase().split(':').at(-1).split('/').at(-1).trim().replace(/[_\s]+/g,'-');
}
export function catalogIconIdentity(entry={},kind='integration'){
 const skill=kind==='skill',name=skillArtworkName(entry.name||entry.id||'local');
 const service=skill?null:serviceArtwork(entry);
 const identity=skill?name:service.identity;
 const text=skill?name:service.text;
 let hash=2166136261;for(let index=0;index<identity.length;index++)hash=Math.imul(hash^identity.charCodeAt(index),16777619)>>>0;
 return {subject:service?.subject||(skill?skillRules:serviceRules).find(([,pattern])=>pattern.test(text))?.[0]||iconSubjects[hash%iconSubjects.length],tone:hash%artwork.tones.length};
}

// Keep discovered and installed cards on the same local artwork. A registry
// namespace or transport is not the service: io.github.foo is not GitHub and
// HTTP should never make an entire connector directory use one globe.
const providerThemes = new Map([
 ['notion.com','notebook'],['linear.app','check'],['figma.com','brush'],['atlassian.com','workflow'],
 ['canva.com','brush'],['learn.microsoft.com','book'],['cloudflare.com','cloud'],['supabase.com','database'],
 ['context7.com','book'],['stripe.com','chart'],['paypal.com','balance'],['postman.com','terminal'],
 ['github.com','branch'],['slack.com','chat'],['drive.google.com','folder'],['calendar.google.com','calendar'],
 ['gmail.com','mail'],['docs.google.com','notebook'],['sheets.google.com','table']
]);
const packageThemes = [
 ['workflow',/subagents?|orchestrat|advisor-flow|straw-boss|atlassian/],
 ['puzzle',/mcp-(?:adapter|extension)|bridge|skills?-tool/],
 ['search',/web-search|web-access|context-search/],
 ['key',/permission|sandbox|auth(?:entication)?(?:-|$)/],
 ['book',/context7|microsoft-learn|documentation/],
 ['memory',/memory|context-(?:view|include)|cache|session/],
 ['brush',/canva|pretty|theme/],['balance',/paypal/],
 ['terminal',/postman|open-tui|harness-runtime/],
 ['check',/goal|plan-mode|todo|tasks?/],['calendar',/sleep-agent|schedule/],
 ['chat',/ask-user|question|optchat|notification|^pi-btw$/],
 ['camera',/vision|lens/],['bolt',/token-speed|optimizer|simplify/],
 ['chart',/otel|charts?/],['globe',/i18n|domain/]
];
function serviceArtwork(entry){
 const host=String(entry.provider||'').trim().toLowerCase();
 const provider=[...providerThemes.keys()].find(domain=>host===domain||host.endsWith('.'+domain));
 if(provider)return {identity:provider,subject:providerThemes.get(provider)};
 const name=skillArtworkName(entry.name||entry.id||'local');
 const key=skillArtworkName(entry.registry||entry.id||'').replace(/^(?:https?|stdio|sse|mcp)$/,'');
 const text=[name,key,entry.category,...(Array.isArray(entry.categories)?entry.categories:[])]
   .filter(v=>v&&!/^(https?|stdio|sse|general|mcp)$/i.test(v)).join(' ').toLowerCase();
 return {identity:name,subject:packageThemes.find(([,pattern])=>pattern.test(text))?.[0],text};
}
