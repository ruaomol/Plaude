import React,{useMemo} from 'react';
import {FileDiff} from '@workspace/diff';
import {parsePatch} from '@workspace/patch';
import {ui} from './localization.mjs';
export default function DiffBody({file,patch,wrap,dark}) {
 const parsed=useMemo(()=>{try{return parsePatch(patch,{cacheKey:file.path+':'+file.revision});}catch{return null;}},[patch,file.path,file.revision]);
 if(!parsed)return <p className="workspace-empty">{ui('无法解析此文件的差异。')}</p>;
 parsed.name=file.path;parsed.prevName=file.previousPath||undefined;
 return <div data-patch-hunks={parsed.hunks.length} data-patch-lines={parsed.unifiedLineCount}><FileDiff fileDiff={parsed} diffStyle="unified" diffIndicators="classic" collapsedContextThreshold={3} overflow={wrap?'wrap':'scroll'} disableFileHeader backgroundColor="transparent" disableWorkerPool themeType={dark?'dark':'light'} theme={dark?'pierre-dark':'pierre-light'} enableLineSelection={false} enableGutterUtility={false}/></div>;
}
