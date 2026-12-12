import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';

export function copyAntigravityFileAssets(referenceRoot) {
  const root=fileURLToPath(new URL('./antigravity-file-assets/',import.meta.url));
  const source=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
  const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
  const read=(file,expected)=>{
    const location=path.join(root,file);
    if(!fs.lstatSync(location).isFile())throw Error('Invalid Antigravity renderer asset: '+file);
    const bytes=fs.readFileSync(location);
    if(digest(bytes)!==expected)throw Error('Antigravity renderer asset changed: '+file);
    return bytes;
  };
  const write=(folder,name,bytes)=>{
    const target=path.join(referenceRoot,folder,name);
    fs.mkdirSync(path.dirname(target),{recursive:true});
    fs.writeFileSync(target,bytes);
  };
  const theme=JSON.parse(read('symbol-icon-theme.json',source.theme.sha256));
  const ids=new Set([theme.file,theme.folder]);
  for(const map of [theme.folderNames,theme.fileNames,theme.fileExtensions,theme.languageIds]){
    for(const icon of Object.values(map))ids.add(icon);
  }
  const names=new Set([...ids].flatMap(icon=>{
    const member=theme.iconDefinitions[icon]?.iconPath.trim();
    if(!member)return [];
    if(!/^\.\/icons\/(files|folders)\/[\w.-]+\.svg$/.test(member))throw Error('Invalid Antigravity file icon member: '+member);
    return [member.slice(2)];
  }));
  if(names.size!==Object.keys(source.assets).length)throw Error('Antigravity file icon inventory changed');
  for(const name of names)write('antigravity-file-icons',name,read(name,source.assets[name]));

  const fonts=JSON.parse(fs.readFileSync(path.join(root,'fonts/SOURCE.json'),'utf8'));
  const faces=read('fonts/FACES.css',fonts.packagedCSS.sha256).toString('utf8')
    .replaceAll('claudex-chat://reference/', 'plaude-chat://reference/');
  const fontURLs=new Set([...faces.matchAll(/url\(plaude-chat:\/\/reference\/antigravity-fonts\/([\w-]+\.woff2)\)/g)].map(match=>match[1]));
  const binaries=Object.keys(fonts.files).filter(file=>file.endsWith('.woff2'));
  if(fontURLs.size!==binaries.length||binaries.some(file=>!fontURLs.has(file))||faces.includes('https:'))throw Error('Antigravity font face inventory changed');
  for(const [name,asset] of Object.entries(fonts.files)){
    if(!/^(?:[\w-]+\.woff2|OFL-googlesans(?:flex|code)?\.txt)$/.test(name))throw Error('Invalid Antigravity font member: '+name);
    write('antigravity-fonts',name,read('fonts/'+name,asset.sha256));
  }
  return faces;
}
