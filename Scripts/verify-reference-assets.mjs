import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
export function verifyReferenceArchive(root){
  const lock=JSON.parse(fs.readFileSync(path.join(root,'reference-lock.json'),'utf8'));
  for(const entry of lock.files){
    const file=path.resolve(root,entry.path);
    if(!file.startsWith(path.resolve(root)+'/')||fs.realpathSync(file)!==file)throw Error('Invalid reference archive path: '+entry.path);
    const hash=crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
    if(hash!==entry.sha256)throw Error('Reference asset hash mismatch: '+entry.path);
  }
  return {version:lock.referenceVersion,files:lock.files.length};
}
if(process.argv[1]&&path.resolve(process.argv[1])===new URL(import.meta.url).pathname)console.log(JSON.stringify(verifyReferenceArchive(path.resolve(process.argv[2]||'Resources/Reference/ClaudeUI'))));
