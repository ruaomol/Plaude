import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

// Fonts and native theme only. The live component now comes from the fixed
// Grok 1.1.0 UI closure, shared with ended-call records and sleeping preview.
export function prepareBotVoiceReference({base,output}) {
 const root=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot110');
 const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 for(const [file,hash]of Object.entries(manifest.files))if(crypto.createHash('sha256').update(fs.readFileSync(path.join(root,file))).digest('hex')!==hash)throw Error('Grok voice source changed: '+file);
 const fonts=path.resolve(base,'../../Resources/Reference/ClaudeUI/runtime');
 const face=(name,file)=>`@font-face{font-family:${name};src:url(data:font/woff2;base64,${fs.readFileSync(file).toString('base64')}) format('woff2');font-weight:100 900;font-display:swap}\n`;
 fs.writeFileSync(path.join(output,'bot-voice.css'),face('Anthropic',path.join(fonts,'native/Typography/AnthropicSans-Roman-Variable-DDVos-BJ.woff2'))+face('Anthropicons',path.join(fonts,'anthropicons-variable.woff2'))+fs.readFileSync(path.join(base,'bot-voice.css'),'utf8'));
 fs.writeFileSync(path.join(output,'bot-voice-source.json'),JSON.stringify({...manifest,component:'Kzn',ports:'Web/ChatSurface/grok-bot-ui-ports.jsx',closure:'Web/ChatSurface/build-grok-bot-ui.mjs'},null,2)+'\n');
 return {};
}
