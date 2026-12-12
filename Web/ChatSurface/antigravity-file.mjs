import theme from './antigravity-file-assets/symbol-icon-theme.json' with {type:'json'};

const mediaExtensions=new Set(['png','jpg','jpeg','svg','gif','webp','ico','webm','mp4','mp3','wav','ogg','m4a','pdf']);
const fileIconRoot='plaude-chat://reference/antigravity-file-icons/';
const ownValue=(map,key)=>Object.hasOwn(map,key)?map[key]:undefined;
const lineNumber=value=>Number.isSafeInteger(value)&&value>=1?value:undefined;

// The Hub's IconPill converts its internal zero-based fragment back to a
// one-based range. ACP already supplies one-based lines to this adapter.
export function antigravityFileParts(path,startLine,endLine) {
  if(typeof path!=='string'||!path)return null;
  let localPath=path, fragment;
  if(path.startsWith('file:')){
    try{
      const uri=new URL(path);
      localPath=decodeURIComponent(uri.pathname);
      fragment=/^#L(\d+)(?::\d+)?(?:-L?(\d+)(?::\d+)?)?$/.exec(uri.hash);
    }catch{}
  }
  const name=localPath.replace(/[/\\]+$/,'').split(/[/\\]/).at(-1)||localPath;
  const dot=name.lastIndexOf('.');
  const extension=dot>0?name.slice(dot+1).toLowerCase():'';
  const explicitStart=lineNumber(startLine);
  const start=explicitStart??lineNumber(Number(fragment?.[1])+1);
  const end=lineNumber(endLine)??(explicitStart===undefined?lineNumber(Number(fragment?.[2])+1):undefined);
  const range=start&&!mediaExtensions.has(extension)?`#L${start}${end>start?`-${end}`:''}`:'';
  return {name,range};
}

// Preserve hga's exact-name and longest compound-extension precedence.
export function antigravityFileIcon(name,directory) {
  const lowerName=name.toLowerCase();
  if(directory===true)return ownValue(theme.folderNames,lowerName)??theme.folder;
  const namedFile=ownValue(theme.fileNames,lowerName);
  if(namedFile)return namedFile;
  if(directory==null){
    const namedFolder=ownValue(theme.folderNames,lowerName);
    if(namedFolder)return namedFolder;
  }
  for(let dot=lowerName.indexOf('.');dot!==-1;dot=lowerName.indexOf('.',dot+1)){
    const matched=ownValue(theme.fileExtensions,lowerName.slice(dot+1));
    if(matched)return matched;
  }
  const lastDot=lowerName.lastIndexOf('.');
  const language=lastDot>0&&lastDot<lowerName.length-1?ownValue(theme.languageIds,lowerName.slice(lastDot+1)):undefined;
  return language??theme.file;
}

export function antigravityFileIconURL(icon) {
  const iconPath=ownValue(theme.iconDefinitions,icon)?.iconPath.trim();
  return iconPath?new URL(iconPath,fileIconRoot).href:undefined;
}

export function registeredAntigravityFile(href,files=[]) {
  if(typeof href!=='string'||!href||href.startsWith('#'))return undefined;
  const exact=files.find(file=>file.id&&(file.href===href||file.path===href));
  if(exact)return exact;
  if(href.startsWith('file:')){
    try{
      const uri=new URL(href);
      if(uri.host||uri.search)return undefined;
      const filePath=decodeURIComponent(uri.pathname);
      return files.find(file=>file.id&&file.path===filePath);
    }catch{return undefined;}
  }
  if(/^[a-z][a-z\d+.-]*:|^[\\/]{2}/i.test(href))return undefined;
  const plain=href.replace(/#L\d+(?::\d+)?(?:-L?\d+(?::\d+)?)?$/,'');
  let spelling;
  try{spelling=decodeURIComponent(plain);}catch{return undefined;}
  if(spelling.startsWith('/'))return files.find(file=>file.id&&file.path===spelling);
  const relative=spelling.replace(/^\.\//,'');
  const matches=files.filter(file=>file.id&&(file.relativePath===relative||!relative.includes('/')&&file.name===relative));
  const exactRelative=matches.find(file=>file.relativePath===relative);
  return exactRelative??(matches.length===1?matches[0]:undefined);
}

// Nlc preserves authored labels. A label that repeats the local absolute path
// keeps the filename and at most 25 characters of its nearest parent paths.
export function antigravityProseFileLabel(label,file) {
  if(typeof label!=='string'||!file.path||label!==file.path&&label!==file.href)return label;
  const parts=file.path.split('/');
  const name=parts.pop();
  if(parts.join('/').length<=25)return file.path;
  parts.shift();
  while(parts.length&&parts.join('/').length>25)parts.shift();
  return '…/'+[...parts,name].join('/');
}
