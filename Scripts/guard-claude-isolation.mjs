// Used as a Node preload for a real production build. Any attempt to discover
// or read the separately installed application fails that build immediately.
import fs from 'node:fs';
import {syncBuiltinESMExports} from 'node:module';
const external=/\/(?:[^/]+\.app(?:\/|$)|Library\/Application Support\/(?:Claude(?:-3p)?|Grok Bot)(?:\/|$)|claudex\/References(?:\/|$))/;
const inspect=value=>{const path=value instanceof URL?value.pathname:String(value);if(external.test(path))throw Error('External Claude dependency: '+path);};
for(const name of ['readFileSync','readdirSync','statSync','lstatSync','accessSync','existsSync','realpathSync','openSync','readFile','readdir','stat','lstat','access','realpath','open']){
  const original=fs[name];fs[name]=function(file,...args){inspect(file);return original.call(this,file,...args);};
}
for(const name of ['readFile','readdir','stat','lstat','access','realpath','open']){
  const original=fs.promises[name];fs.promises[name]=function(file,...args){inspect(file);return original.call(this,file,...args);};
}
syncBuiltinESMExports();
