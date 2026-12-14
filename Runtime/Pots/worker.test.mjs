import assert from 'node:assert/strict';
import {test} from 'node:test';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {randomUUID} from 'node:crypto';
import {once} from 'node:events';

const entry=process.env.PLAUDE_POTS_TEST_WORKER || fileURLToPath(new URL('../../.build/Pots/worker.mjs',import.meta.url));
function worker(db,offset=0){
  // Only the isolated scheduler clock advances. No real clock or wake is changed.
  const args=offset?['--import','data:text/javascript,'+encodeURIComponent('const now=Date.now;Date.now=()=>now()+'+offset)]:[];
  const child=spawn(process.execPath,[...args,entry,db],{stdio:['pipe','pipe','inherit']});
  const log=[],checks=new Set();
  const lines=createInterface({input:child.stdout});
  lines.on('line',line=>{
    const row=JSON.parse(line);
    log.push(row);
    for(const check of checks)check(row);
  });
  const wait=fn=>new Promise((resolve,reject)=>{
    const check=row=>{
      if(!fn(row))return;
      checks.delete(check);clearTimeout(timer);resolve(row);
    };
    const timer=setTimeout(()=>{checks.delete(check);reject(Error('Timeout '+fn+' '+JSON.stringify(log.slice(-2))));},9000);
    const found=log.find(fn);
    if(found)check(found);
    else checks.add(check);
  });
  async function send(op,fields){
    const request=randomUUID();
    child.stdin.write(JSON.stringify({op,request,...fields})+'\n');
    const reply=await wait(m=>m.reply===request);
    assert.equal(reply.error,undefined);
    return reply.result;
  }
  return {send,wait,log,child,async close(kill=false){
    if(child.exitCode!==null||child.signalCode!==null)return;
    const exit=once(child,'exit');
    if(kill)child.kill('SIGKILL');else child.stdin.end();
    await exit;
  }};
}
test('Pi Durable reopens a scheduled Pots job and keeps one answer per attempt',async t=>{
  const dir=mkdtempSync(path.join(tmpdir(),'plaude-pots-'));
  const db=path.join(dir,'worker.sqlite');
  let w=worker(db);
  t.after(async()=>{await w.close();rmSync(dir,{recursive:true,force:true});});
  await w.wait(m=>m.event==='ready');
  const job={id:randomUUID(),kind:'dot',target:'main',prompt:'Check the project',cron:'',at:Date.now()+550};
  assert.equal(await w.send('schedule',job),'scheduled');
  assert.equal(await w.send('schedule',job),'duplicate');
  await w.close();
  w=worker(db);
  const offer=await w.wait(m=>m.event==='offer');
  const fields={id:job.id,run:1,session:'fixture'};
  assert.equal(offer.job.prompt,job.prompt);
  assert.equal(await w.send('claim',{...fields,run:0}),'stale');
  assert.equal(await w.send('claim',fields),'claimed');
  assert.equal(await w.send('claim',fields),'stale');
  assert.equal(await w.send('result',{...fields,session:'unrelated',status:'done'}),'stale');
  assert.equal(await w.send('result',{...fields,status:'done',answer:'written'}),'recorded');
  assert.equal(await w.send('result',{...fields,status:'done',answer:'duplicate'}),'stale');
  await w.wait(m=>m.jobs?.some(j=>j.status==='done'&&j.unread));
  for(let i=0;i<50;i++){
    if((await w.send('inspect',{}))[0]?.endedAt)break;
    await new Promise(resolve=>setTimeout(resolve,10));
  }
  const children=await w.send('inspect',{});
  assert.equal(children.length,1);
  assert.ok(children[0].endedAt&&!children[0].failed);
  await w.close();
  w=worker(db);
  await w.wait(m=>m.jobs?.some(j=>j.id===job.id&&j.status==='done'&&j.unread));
  assert.equal(await w.send('seen',fields),'seen');
  const daily={...job,kind:'bot',session:'canonical',target:'team',id:randomUUID(),cron:'30 9 * * *',at:Date.now()};
  assert.equal(await w.send('schedule',daily),'scheduled');
  const next=await w.wait(m=>m.event==='offer'&&m.job.id===daily.id);
  assert.ok(next.job.at>Date.now());
  assert.equal(await w.send('claim',{id:daily.id,run:1,session:daily.session}),'claimed');
  await w.close(true);
  w=worker(db);
  await w.wait(m=>m.jobs?.some(j=>j.id===daily.id&&j.status==='review'));
  assert.equal(w.log.filter(m=>m.event==='offer').length,0);
  assert.equal(await w.send('cancel',{id:daily.id,run:1}),'cancelled');
  const pending={...job,id:randomUUID(),at:Date.now()+90000};
  assert.equal(await w.send('schedule',pending),'scheduled');
  assert.equal(await w.send('cancel',{id:pending.id,run:0}),'cancelled');
  await w.close();
  w=worker(db);
  const final=await w.wait(m=>m.event==='state');
  assert.deepEqual(final.jobs.map(j=>[j.id,j.unread]),[[job.id,false]]);
});

test('daily results notify on changes only and retired coworkers never wake again',async t=>{
  const dir=mkdtempSync(path.join(tmpdir(),'plaude-pots-daily-'));
  const db=path.join(dir,'worker.sqlite');
  let w=worker(db);
  t.after(async()=>{await w.close();rmSync(dir,{recursive:true,force:true});});
  await w.wait(m=>m.event==='ready');
  const job={id:randomUUID(),kind:'bot',target:'research',session:'ivy',prompt:'Check status',cron:'30 9 * * *',changesOnly:true,at:Date.now()};
  assert.equal(await w.send('schedule',job),'scheduled');
  for(const run of [1,2,3,4]){
    const offer=await w.wait(m=>m.event==='offer'&&m.job.run===run);
    const fields={id:job.id,run,session:job.session};
    assert.equal(await w.send('claim',fields),'claimed');
    if(run===4){
      assert.equal(await w.send('retire',{...fields,session:'former'}),'stale');
      assert.equal(await w.send('retire',fields),'cancelled');
      assert.equal(await w.send('result',{...fields,status:'done'}),'stale');
    } else {
      const digest=Buffer.alloc(32,run===3?2:1).toString('base64');
      assert.equal(await w.send('result',{...fields,status:'done',answer:'same excerpt',digest}),'recorded');
      const report=await w.wait(m=>m.jobs?.some(j=>j.run===run&&j.status==='done'));
      assert.equal(report.jobs[0].unread,run!==2);
      await w.send('seen',fields);
    }
    await w.close();
    w=worker(db,Math.max(0,offer.job.at-Date.now()+1000));
  }
  const final=await w.wait(m=>m.event==='state');
  assert.equal(final.jobs.length,0);
});

test('Cuet one-shot receipt is durable, scoped, timestamped and never leaks the prompt',async t=>{
  const dir=mkdtempSync(path.join(tmpdir(),'plaude-pots-cuet-'));
  const db=path.join(dir,'worker.sqlite');
  let w=worker(db);
  t.after(async()=>{await w.close();rmSync(dir,{recursive:true,force:true});});
  await w.wait(m=>m.event==='ready');
  const job={id:randomUUID(),kind:'dot',target:'owner-channel',prompt:'Build fixture page',cron:'',at:Date.now(),fromCuet:true};
  assert.equal(await w.send('schedule',job),'scheduled');
  const admission=await w.wait(m=>m.event==='offer');
  assert.equal(admission.job.fromCuet,true);
  const fields={id:job.id,run:1,session:'duet-work-session'};
  assert.equal(await w.send('claim',fields),'claimed');
  assert.equal(await w.send('result',{...fields,session:'interactive',status:'done',answer:'wrong'}),'stale');
  assert.equal(await w.send('result',{...fields,status:'done',answer:'result from the separate worker'}),'recorded');
  const completed=await w.wait(m=>m.jobs?.some(j=>j.id===job.id&&j.status==='done'));
  const result=completed.jobs.find(j=>j.id===job.id);
  assert.equal(result.resultSummary,'result from the separate worker');
  assert.ok(result.finishedAt>0);
  assert.equal(result.prompt,undefined);
  assert.equal(result.receipt,undefined);
  await w.close();
  w=worker(db);
  const restored=await w.wait(m=>m.jobs?.some(j=>j.id===job.id&&j.status==='done'));
  assert.deepEqual(restored.jobs.find(j=>j.id===job.id),result);
});

test('Cuet cancellation crosses a starting run transition without losing the task identity',async t=>{
  const dir=mkdtempSync(path.join(tmpdir(),'plaude-pots-cancel-cuet-'));
  const w=worker(path.join(dir,'worker.sqlite'));
  t.after(async()=>{await w.close();rmSync(dir,{recursive:true,force:true});});
  await w.wait(m=>m.event==='ready');
  const job={id:randomUUID(),kind:'dot',target:'owner-channel',prompt:'Write local draft',cron:'',at:Date.now(),fromCuet:true};
  assert.equal(await w.send('schedule',job),'scheduled');
  await w.wait(m=>m.event==='offer'&&m.job.id===job.id&&m.job.run===1);
  assert.equal(await w.send('cancel',{id:job.id,run:0}),'stale');
  assert.equal(await w.send('cancelCuet',{id:job.id,target:'wrong-channel'}),'stale');
  assert.equal(await w.send('cancelCuet',{id:job.id,target:job.target}),'cancelled');
  assert.equal(await w.send('claim',{id:job.id,run:1,session:'late-worker'}),'stale');
});

test('Cuet amends queued input before claim and resumes only the original session without replaying the prompt',async t=>{
  const dir=mkdtempSync(path.join(tmpdir(),'plaude-pots-amend-cuet-'));
  const w=worker(path.join(dir,'worker.sqlite'));
  t.after(async()=>{await w.close();rmSync(dir,{recursive:true,force:true});});
  await w.wait(m=>m.event==='ready');
  const job={id:randomUUID(),kind:'dot',target:'owner-channel',prompt:'Original edit, never replay',cron:'',at:Date.now(),fromCuet:true};
  assert.equal(await w.send('schedule',job),'scheduled');
  await w.wait(m=>m.event==='offer'&&m.job.id===job.id&&m.job.run===1);
  assert.equal(await w.send('amendCuet',{id:job.id,target:'another-channel',text:'Wrong owner',run:1}),'stale');
  assert.equal(await w.send('amendCuet',{id:job.id,target:job.target,text:'Adjust color',run:1}),'amended');
  const initial={id:job.id,run:1,session:'exact-pi-session',includePrompt:true};
  const claim=await w.send('claim',initial);
  assert.equal(claim.claimed,true);
  assert.match(claim.prompt,/Original edit, never replay[\s\S]+Adjust color/);
  assert.deepEqual(await w.send('amendCuet',{id:job.id,target:job.target,text:'Live original task',run:1}),{busy:true,session:initial.session,run:1});
  assert.equal(await w.send('amendCuet',{id:job.id,target:job.target,text:'Not stopped',run:1,resume:true}),'stale');
  assert.equal(await w.send('result',{...initial,status:'done',answer:'Finished first generation'}),'recorded');
  assert.equal(await w.send('amendCuet',{id:job.id,target:job.target,text:'Only add credits',run:1,resume:true}),'continued');
  const next=await w.wait(m=>m.event==='offer'&&m.job.id===job.id&&m.job.run===2);
  assert.equal(next.job.session,initial.session);
  assert.equal(next.job.prompt,'Only add credits');
  assert.equal(await w.send('claim',{...initial,run:2,session:'duplicate-pi-session'}),'stale');
  assert.deepEqual(await w.send('claim',{...initial,run:2}),{claimed:true,prompt:'Only add credits'});
  assert.equal(await w.send('result',{...initial,run:2,status:'done',answer:'Finished continuation'}),'recorded');
  const final=await w.wait(m=>m.jobs?.some(j=>j.id===job.id&&j.run===2&&j.status==='done'));
  assert.equal(final.jobs.length,1);
  assert.equal(final.jobs[0].resultSummary,'Finished continuation');
});
