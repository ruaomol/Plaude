import React from 'react';
import {renderToStaticMarkup} from 'react-dom/server';
import {ReferenceContent} from '../reference-markdown.jsx';
import {ToolSections} from '../tool-code.jsx';
import {CodeMarkdown} from '../code-markdown.jsx';
import {RendererEnvironment} from '../renderer-host.jsx';
import {GrokAssistantMessage} from '@grok/chat';
import {GrokMessageSlot} from '../grok-chat-ports.jsx';
import {OperationalMessage} from '../operational-message.jsx';
import {setInterfaceLocale} from '../localization.mjs';
export function renderCodeMarkup(text){return renderToStaticMarkup(<CodeMarkdown text={text}/>);}
export function renderReferenceMarkup(text,{human=false,thought=false}={}) {
  return renderToStaticMarkup(<ReferenceContent text={text} human={human} thought={thought}/>);
}
export function renderToolSections(sections){return renderToStaticMarkup(<ToolSections sections={sections}/>);}
export function renderBotMarkup(text,options={}){return renderToStaticMarkup(<RendererEnvironment.Provider value={{botDialogue:true,bots:[{id:'self',name:'Plaude'},{id:'peer',name:'小橙'}],botActorID:'self',reduced:true,onAction:()=>{},...options}}><GrokMessageSlot.Provider value={{name:'Plaude',body:<ReferenceContent text={text}/>}}><GrokAssistantMessage content={text}/></GrokMessageSlot.Provider></RendererEnvironment.Provider>);}
export function renderOperationalMessage(text,locale){
 setInterfaceLocale(locale);
 try{return renderToStaticMarkup(<OperationalMessage id="native-input" origin="voice_work"><ReferenceContent text={text} human/></OperationalMessage>);}
 finally{setInterfaceLocale('zh-CN');}
}
