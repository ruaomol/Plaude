// Private stdio transport. The harness owns durable admissions, timers and
// reporters. Only Plaude can execute a turn, in its exact Pi RPC session.
import {createInterface} from 'node:readline';
import {BACKGROUND_CONTEXT as ctx} from '@earendil-works/chord/context';
import {createAssistantMessageEventStream} from '@earendil-works/pi-ai/utils/event-stream';
import {Harness,createRegistry,defineDoc,defineExtension,defineTask,ROOT_CONVERSATION_ID as rootID} from '@earendil-works/pi-durable';
import {openNodeSqliteStorage} from '@earendil-works/pi-durable/storage/sqlite/node';
import {Children,childrenExtension,childInfo,shownChildren} from '../../Resources/Reference/Pots/src/agent/children.ts';
import {endedBy} from '../../Resources/Reference/Pots/src/core/outage.ts';
import {routineProblem,nextAfter} from 'pots:routines';

process.umask(0o077);
const emit=value=>process.stdout.write(JSON.stringify(value)+'\n');
const deliveries=new Map();
const Agenda=defineDoc({kind:'plaude.agenda',version:1,scope:'conversation',history:'latest',fork:'initial',
  initial:()=>({jobs:{}}),checkpointWhen:()=>true});
const update=fn=>root.commit(async tx=>fn((await tx.doc(Agenda,rootID)).jobs,tx),ctx);
const ref=id=>({provider:'plaude',modelId:id});
const children=childrenExtension({
  max:()=>6, mainModel:()=>ref('root'), extensions:()=>({add:[],remove:[]}),
  settled:()=>{}, place:()=>undefined,at:()=>undefined,
  failed:async failure=>{
    await update(jobs=>{
      const job=jobs[failure.child.routine];
      if(job && job.child===failure.child.id && ['offered','running','starting'].includes(job.status)){
        job.status='review';job.unread=true;job.finishedAt=Date.now();
      }
    });
    return failure.reporter;
  },
  withdraw:async()=>{}
});
const terminal={status:'terminal',outcome:{status:'completed',result:null}};
const Wake=defineTask({
  name:'plaude.routine',version:1,initial:()=>({phase:'deliver'}),
  phases:{deliver:async(task,runtime,context)=>{
    await runtime.commit(async tx=>{
      const job=(await tx.doc(Agenda,rootID)).jobs[task.input.id];
      if(!job||job.cancelled||job.wake!==task.id)return terminal;
      const sleep=until=>({status:'sleeping',until,checkpoint:{phase:'deliver'}});
      const now=runtime.now();
      if(job.at>now)return sleep(job.at);
      if(['offered','starting','running'].includes(job.status))return sleep(now+15000);
      if(job.status!=='scheduled'&&job.status!=='done')return terminal;
      const run=job.run+1;
      const start=await children.start(tx,{title:job.title,brief:job.prompt,from:'Plaude',
        place:job.target,routine:job.id,model:ref(job.id+'_'+run),thinking:'off'},now);
      if(!start.id)return sleep(now+5000);
      job.run=run;job.child=start.id;job.status='starting';
      delete job.receipt;delete job.finishedAt;
      if(!job.cron)return terminal;
      job.at=nextAfter({every_ms:null,cron:job.cron,created_at:job.created},now);
      return sleep(job.at);
    },context);
  }},
  abort:(_,runtime,context)=>runtime.commit(()=>({status:'terminal',outcome:{status:'aborted'}}),context)
});

// A pi-ai stream is a bridge to the existing session, never a second
// inference. A durable claim precedes any action in the desktop process.
function streamSimple(model,_input,options){
  const stream=createAssistantMessageEventStream();
  const [id,run]=model.id.split('_');
  const token=model.id;
  let finished=false;
  const deliver=(status,answer)=>{
    if(finished)return;
    finished=true;
    deliveries.delete(token);
    options.signal?.removeEventListener('abort',abort);
    const ok=status==='done';
    const message={role:'assistant',api:model.api,provider:model.provider,model:model.id,timestamp:Date.now(),
      content:ok?[{type:'text',text:answer||'✓'}]:[],
      usage:{input:0,output:0,cacheRead:0,cacheWrite:0,totalTokens:0,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}},
      stopReason:ok?'stop':'error',...(!ok?{errorMessage:'Plaude '+status}:{})};
    stream.push(ok?{type:'done',reason:'stop',message}:{type:'error',reason:'error',error:message});
    stream.end();
  };
  const abort=()=>deliver('cancelled');
  options.signal?.addEventListener('abort',abort,{once:true});
  deliveries.set(token,deliver);
  void update(jobs=>{
    const job=jobs[id];
    if(!job||job.run!==Number(run)||job.cancelled)return {status:'cancelled'};
    if(job.receipt)return {...job.receipt};
    if(job.status==='running'||job.status==='review'){
      // A crash after native admission may have changed the world already.
      job.status='review';job.unread=true;job.finishedAt=Date.now();
      return {status:'review'};
    }
    job.status='offered';
    return {status:'offered',job:JSON.parse(JSON.stringify(job))};
  }).then(result=>{
    if(finished)return;
    if(result.status==='offered')emit({event:'offer',token,job:result.job});
    else deliver(result.status,result.answer);
  }).catch(()=>deliver('failed'));
  return stream;
}
const models={
  getAuth(){return undefined;},
  getModel(provider,id){if(provider!=='plaude')return undefined;
    return {provider,id,api:'plaude-rpc',name:'Pi',baseUrl:'',reasoning:false,input:['text'],
      cost:{input:0,output:0,cacheRead:0,cacheWrite:0},contextWindow:200000,maxTokens:16384};},
  streamSimple
};
const registry=createRegistry();
registry.install(children.extension);
registry.install(defineExtension({name:'plaude.wake',tasks:[Wake]}));
const harness=await Harness.open(await openNodeSqliteStorage(process.argv[2]),{models,registry,
  onReport:r=>console.error('Pots',r.kind,String(r.error).slice(0,240))},ctx);
const root=await harness.root(ctx,{agent:{model:ref('root')}});
await root.commit(async tx=>{ await tx.doc(Agenda,rootID);await tx.doc(Children,rootID); },ctx);
const agenda=await harness.observeDoc(Agenda,rootID,{advance(change){
  if(change.kind==='value')publish(change.value);
},end(){}},ctx);
function artifactReceipt(rows){
  if(!Array.isArray(rows))return [];
  return rows.slice(0,24).filter(row=>row && typeof row.relativePath==='string'
    && row.relativePath.length<=768 && !row.relativePath.split('/').some(part=>!part||part.startsWith('.'))
    && typeof row.device==='string' && /^-?[0-9]{1,20}$/.test(row.device)
    && typeof row.inode==='string' && /^[0-9]{1,20}$/.test(row.inode)
    && Number.isSafeInteger(row.byteCount) && row.byteCount>=0
    && typeof row.modified==='string' && /^-?[0-9]{1,20}\.[0-9]{1,9}$/.test(row.modified))
    .map(({relativePath,device,inode,byteCount,modified})=>({relativePath,device,inode,byteCount,modified}));
}
function publish(doc){
  const jobs=Object.values(doc.jobs).filter(j=>!j.hidden).map(({prompt,receipt,lastDigest,...job})=>({
    ...job,...(job.fromCuet&&receipt?.answer ? {resultSummary:receipt.answer.slice(0,12000)} : {}),
    ...(job.fromCuet&&receipt?.artifacts?.length ? {artifacts:receipt.artifacts} : {})
  }));
  emit({event:'state',jobs});
}
publish(agenda.value);
harness.resume();

const background={ownership:{kind:'conversation'},background:true,conversationId:rootID};
const knownId=id=>typeof id==='string'&&/^[a-fA-F0-9-]{36}$/.test(id);
async function command(m){
  if(m.op==='inspect'){
    const state=await harness.snapshot(Children,rootID,ctx);
    return shownChildren(Object.values(state.children).map(childInfo));
  }
  if(!knownId(m.id))throw Error('job id');
  if(m.op==='schedule'){
    if(!['dot','bot'].includes(m.kind)||typeof m.target!=='string'||!m.target||typeof m.prompt!=='string'||
      !m.prompt.trim()||m.prompt.length>32000||!Number.isSafeInteger(m.at)||m.at<0||
      typeof m.cron!=='string'||(m.cron&&routineProblem({cron:m.cron,child:m.prompt},Date.now())))throw Error('schedule');
    return update(async(jobs,tx)=>{
      if(jobs[m.id])return 'duplicate';
      const wake=await tx.createTask(Wake,{id:m.id},background);
      jobs[m.id]={id:m.id,kind:m.kind,target:m.target,session:m.session||'',title:m.prompt.trim().slice(0,120),
        prompt:m.prompt,at:m.at,cron:m.cron,fromCuet:m.kind==='dot'&&!m.cron&&m.fromCuet===true,changesOnly:!!m.cron&&m.changesOnly===true,status:'scheduled',run:0,wake,created:Date.now(),unread:false};
      return 'scheduled';
    });
  }
  const token=m.id+'_'+m.run;
  const result=await update(async(jobs,tx)=>{
    if(m.op==='amendCuet'){
      const j=jobs[m.id];
      const text=typeof m.text==='string'?m.text.trim():'';
      if(!j||j.hidden||!j.fromCuet||j.target!==m.target||!text||text.length>16000)return 'stale';
      if(m.resume===true){
        // New generation of the same job/session, containing only new input.
        if(!j.session||!['done','review','failed','cancelled'].includes(j.status)||j.run!==m.run)return 'stale';
        const wake=await tx.createTask(Wake,{id:j.id},background);
        j.prompt=text;j.at=Date.now();j.status='scheduled';j.wake=wake;j.unread=false;j.cancelled=false;
        delete j.receipt;delete j.finishedAt;delete j.failure;
        return 'continued';
      }
      if(j.status==='running')return {busy:true,session:j.session,run:j.run};
      if(!['scheduled','starting','offered'].includes(j.status)||j.run<m.run||j.run>m.run+1)return 'stale';
      const appended=j.prompt+'\n\nLatest explicit changes to this same task (apply if different from the earlier request):\n'+text;
      if(appended.length>32000)return 'tooLarge';
      j.prompt=appended;
      return 'amended';
    }
    if(m.op==='cancelCuet'){
      const j=jobs[m.id];
      if(!j||j.hidden||!j.fromCuet||m.target!==j.target)return 'stale';
      if(j.status==='running')return {busy:true,session:j.session,run:j.run};
      if(!['scheduled','starting','offered'].includes(j.status))return 'stale';
      j.cancelled=true;j.status='cancelled';j.unread=false;j.hidden=true;
      return {wake:j.wake,token:j.id+'_'+j.run};
    }
    const j=jobs[m.id];
    if(!j||j.run!==m.run||j.hidden)return 'stale';
    if(m.op==='seen'){j.unread=false;return 'seen';}
    if(m.op==='cancel'||m.op==='retire'){
      if(m.op==='retire'&&(!m.session||j.session!==m.session))return 'stale';
      if(m.op==='cancel'&&j.status==='running')return 'busy';
      j.cancelled=true;j.status='cancelled';j.unread=false;j.hidden=true;
      return {wake:j.wake};
    }
    if(m.op==='claim'&&j.status==='offered'&&deliveries.has(token)){
      if(j.fromCuet&&j.session&&j.session!==m.session)return 'stale';
      j.status='running';j.session=m.session;j.unread=false;
      return m.includePrompt===true&&j.fromCuet?{claimed:true,prompt:j.prompt}:'claimed';
    }
    if(m.op==='result'&&j.status==='running'&&m.session===j.session&&!j.receipt){
      const status=['done','cancelled','review','failed'].includes(m.status)?m.status:'failed';
      j.status=status;j.finishedAt=Date.now();
      const digest=typeof m.digest==='string'&&m.digest.length===44?m.digest:undefined;
      const unchanged=j.changesOnly&&digest&&j.lastDigest===digest;
      j.unread=status!=='cancelled'&&!(status==='done'&&unchanged);
      if(status==='done')j.lastDigest=digest;
      j.receipt={status,answer:String(m.answer||'').slice(0,16000)};
      if(j.fromCuet&&(status==='done'||status==='review'))j.receipt.artifacts=artifactReceipt(m.artifacts);
      if(status==='failed')j.failure=endedBy(String(m.error||''));
      return 'recorded';
    }
    return 'stale';
  });
  if(result?.wake){
    deliveries.get(result.token||token)?.('cancelled');
    await harness.abortTask(result.wake,ctx);
    return 'cancelled';
  }
  if(result==='recorded')deliveries.get(token)?.(m.status,m.answer);
  return result;
}
const lines=createInterface({input:process.stdin,crlfDelay:Infinity});
emit({event:'ready'});
for await(const line of lines){
  let m;
  try{m=JSON.parse(line);emit({reply:m.request,result:await command(m)});}
  catch(error){emit({reply:m?.request,error:String(error.message).slice(0,140)});}
}
agenda.detach();
await harness.close(ctx);
