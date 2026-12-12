// Build regression: deny access to the original installation and previous user
// asset caches. The dependency generator must work from the project archive.
import fs from 'node:fs';
import os from 'node:os';
const denied=['/Applications/Claude.app',os.homedir()+'/Applications/Claude.app',...['Reference','Typography','Activity'].map(name=>os.homedir()+'/Library/Application Support/Claudex/'+name)];
const guard=value=>{const file=value instanceof URL?value.pathname:String(value);if(denied.some(root=>file===root||file.startsWith(root+'/')))throw Error('External reference dependency: '+file);};
for(const name of ['readFileSync','copyFileSync','cpSync','existsSync','statSync','lstatSync','readdirSync','openSync']){const original=fs[name];fs[name]=function(file,...rest){guard(file);return Reflect.apply(original,this,[file,...rest]);};}
