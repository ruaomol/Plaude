import React from 'react';
const baseIntl=Symbol('desktop-base-intl');
const adapters=new WeakMap();
const staticTag=/<\/?([A-Za-z][A-Za-z0-9_-]*)>/;
const numberValues=values=>Object.fromEntries(Object.entries(values).filter(([,value])=>typeof value==='number'));

// Keep ordinary formatMessage calls string-valued. Rich messages use the same
// React formatter whether invoked directly or through FormattedMessage.
export function createDesktopIntl(intl) {
 if(intl[baseIntl])return intl;
 if(adapters.has(intl))return adapters.get(intl);
 // The desktop date-grouped list uses the full FormatJS formatting port,
 // whereas the host message catalogue intentionally supplies strings only.
 // Keep locale-sensitive date/number formatting in this same thin adapter.
 const date=(value,options)=>new Intl.DateTimeFormat(intl.locale,options).format(value===undefined?Date.now():new Date(value));
 const adapter={...intl,[baseIntl]:intl,
 formatDate:intl.formatDate?.bind(intl)||date,
 formatTime:intl.formatTime?.bind(intl)||((value,options={})=>date(value,{hour:'numeric',minute:'numeric',...options})),
 formatNumber:intl.formatNumber?.bind(intl)||((value,options)=>new Intl.NumberFormat(intl.locale,options).format(value)),
 formatRelativeTime:intl.formatRelativeTime?.bind(intl)||((value,unit,options)=>new Intl.RelativeTimeFormat(intl.locale,options).format(value,unit)),
 formatDateToParts:intl.formatDateToParts?.bind(intl)||((value,options)=>new Intl.DateTimeFormat(intl.locale,options).formatToParts(new Date(value))),
 formatMessage(message,values={}) {
  const pattern=intl.formatMessage(message,numberValues(values));
  const nodes=Object.values(values).some(value=>React.isValidElement(value)||Array.isArray(value));
  return staticTag.test(pattern)||nodes?formatDesktopMessage(intl,message,values):intl.formatMessage(message,values);
 }};
 adapters.set(intl,adapter);
 return adapter;
}

// Original desktop messages use FormatJS rich-text values, for example
// <muted>Sort ·</muted> {label}, with muted: chunks => <span>{chunks}</span>.
// Parse only the translated, bundled message. Interpolated strings and React
// nodes are inserted afterwards, so user labels can never become markup.
export function formatDesktopMessage(intl,message,values={}) {
 intl=intl[baseIntl]||intl;
 const pattern=intl.formatMessage(message,numberValues(values));
 const root={parts:[]},stack=[root];let cursor=0,key=0;
 const appendText=text=>{
  for(const part of text.split(/(\{[A-Za-z_]\w*\})/g)) {
   if(!part)continue;
   const name=/^\{([A-Za-z_]\w*)\}$/.exec(part)?.[1];
   const value=name&&Object.hasOwn(values,name)?values[name]:part;
   const node=React.isValidElement(value)||Array.isArray(value)?React.createElement(React.Fragment,{key:'value-'+key++},React.Children.toArray(value)):typeof value==='function'?part:typeof value==='boolean'?String(value):value;
   stack.at(-1).parts.push(node);
  }
 };
 const close=()=>{
  const frame=stack.pop(),render=Object.hasOwn(values,frame.tag)?values[frame.tag]:undefined;
  const children=typeof render==='function'?render(frame.parts):frame.parts;
  stack.at(-1).parts.push(React.createElement(React.Fragment,{key:'message-'+key++},children));
 };
 for(const token of pattern.matchAll(/<\/?([A-Za-z][A-Za-z0-9_-]*)>/g)) {
  appendText(pattern.slice(cursor,token.index));cursor=token.index+token[0].length;
  if(token[0][1]!=='/')stack.push({tag:token[1],parts:[]});
  else if(stack.at(-1).tag===token[1])close();
 }
 appendText(pattern.slice(cursor));
 // Static catalog mistakes should retain their text, without exposing internal
 // formatting markers in the interface. Unknown tags add no HTML elements.
 while(stack.length>1)close();
 return root.parts;
}
