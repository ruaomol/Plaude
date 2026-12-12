import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
export function verifyOrbSource(){
  const root=path.resolve(fileURLToPath(new URL('../../Resources/Companion/OrbCordis/',import.meta.url)));
  const manifest=JSON.parse(fs.readFileSync(path.join(root,'UPSTREAM.json'),'utf8'));
  if(manifest.commit!=='317ec4a134c859738402ffc64eac03176d9170d6')throw Error('Unreviewed Orb Cordis input');
  for(const entry of manifest.files){const file=path.resolve(root,entry.file);if(!file.startsWith(root+'/')||crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex')!==entry.sha256)throw Error('Orb Cordis source changed: '+entry.file);}
  return manifest;
}
