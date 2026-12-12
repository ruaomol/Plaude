import chinese from './zh-CN.json' with {type:'json'};
import japanese from './ja-JP.json' with {type:'json'};
import interfaceMessages from '../../Resources/InterfaceTranslations.json' with {type:'json'};
const supported=new Set(['zh-CN','en-US','ja-JP']);
const cjkOrders={'zh-CN':'zh-hans','ja-JP':'ja'};
let locale='zh-CN';const listeners=new Set();
export const getInterfaceLocale=()=>locale;
export const subscribeLocale=listener=>{listeners.add(listener);return()=>listeners.delete(listener);};
export function setInterfaceLocale(value){
 if(!supported.has(value))return;
 if(typeof document!=='undefined'){
  const root=document.documentElement,cjkOrder=cjkOrders[value];
  if(root.lang!==value)root.lang=value;
  if(cjkOrder&&root.dataset.cjkOrder!==cjkOrder)root.dataset.cjkOrder=cjkOrder;
  else if(!cjkOrder&&root.dataset.cjkOrder)delete root.dataset.cjkOrder;
 }
 if(value===locale)return;
 locale=value;
 for(const listener of listeners)listener();
}
function formatPattern(text,values,language){
 const plural=text.match(/^\{(\w+), plural, one \{([^{}]*)\} other \{([^{}]*)\}\}$/);
 if(plural)text=(new Intl.PluralRules(language).select(Number(values[plural[1]]))==='one'?plural[2]:plural[3]).replaceAll('#',String(values[plural[1]]));
 return text.replace(/\{(\w+)\}/g,(placeholder,key)=>Object.hasOwn(values,key)?String(values[key]):placeholder);
}
export function ui(text,values={},language=locale){return formatPattern(interfaceMessages[language]?.[text]??text,values,language);}
export function formatInterfaceMessage({defaultMessage=''},values={},language=locale){
 const translated=language==='zh-CN'?(chinese[defaultMessage]??defaultMessage):language==='ja-JP'?(japanese[defaultMessage]??interfaceMessages[language]?.[chinese[defaultMessage]??defaultMessage]??defaultMessage):(interfaceMessages[language]?.[defaultMessage]??defaultMessage);
 return formatPattern(translated,values,language);
}
const catalogs=Object.fromEntries([...supported].map(language=>[language,{locale:language,formatMessage:(message,values)=>formatInterfaceMessage(message,values,language)}]));
export const getIntl=language=>catalogs[language]??catalogs['zh-CN'];
export const intl=catalogs['zh-CN'];
export const cdsLabels={failed:'失败',stopped:'已停止',denied:'已拒绝',blocked:'需要批准',busy:'正在运行',cancel:'取消',clear:'清除',close:'关闭',confirm:'确认',loading:'正在加载',moreOptions:'更多选项',searchLanguages:'搜索语言',noLanguagesFound:'没有匹配的语言',language:'语言',oneLanguageFound:'找到 1 种语言',nLanguagesFound:'找到 {count} 种语言'};
const englishLabels={failed:'Failed',stopped:'Stopped',denied:'Denied',blocked:'Needs approval',busy:'running',cancel:'Cancel',clear:'Clear',close:'Close',confirm:'Confirm',loading:'Loading',moreOptions:'More options',searchLanguages:'Search languages',noLanguagesFound:'No languages found',language:'Language',oneLanguageFound:'1 language found',nLanguagesFound:'{count} languages found'};
const japaneseLabels={failed:'失敗',stopped:'停止済み',denied:'拒否済み',blocked:'承認が必要',busy:'実行中',cancel:'キャンセル',clear:'クリア',close:'閉じる',confirm:'確認',loading:'読み込み中',moreOptions:'その他の操作',searchLanguages:'言語を検索',noLanguagesFound:'該当する言語はありません',language:'言語',oneLanguageFound:'1 件の言語',nLanguagesFound:'{count} 件の言語'};
export const resolveCDSLabel=(key,fallback,values={},language=locale)=>formatPattern((language==='en-US'?englishLabels:language==='ja-JP'?japaneseLabels:cdsLabels)[key]??formatInterfaceMessage({defaultMessage:fallback},values,language),values,language);
