import assert from "node:assert/strict";
import {mkdtempSync, mkdirSync, writeFileSync, symlinkSync, linkSync, rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {test} from "node:test";
import {duetJobFileScope, installPolicy} from "../../Resources/RuntimeBridge/plaude-policy.mjs";

test("Duet project file actions are local, symlink-safe, and not shell", async t => {
  const base=mkdtempSync(join(tmpdir(),"plaude-duet-scope-"));
  t.after(()=>rmSync(base,{recursive:true,force:true}));
  const root=join(base,"job"), other=join(base,"other");
  mkdirSync(root); mkdirSync(other);
  writeFileSync(join(other,"notes.txt"),"fixture");
  symlinkSync(other,join(root,"external"));
  linkSync(join(other,"notes.txt"),join(root,"hardlink.txt"));
  const scope=(toolName,path)=>duetJobFileScope({toolName,input:{path}},root);
  assert.equal(scope("write","index.html"),"workspace");
  assert.equal(scope("edit","assets/app.css"),"workspace");
  assert.equal(scope("read","../other/notes.txt"),"approval");
  assert.equal(scope("write","file://"+join(other,"notes.txt")),"approval");
  assert.equal(scope("read","external/notes.txt"),"blocked");
  assert.equal(scope("read","hardlink.txt"),"blocked");
  assert.equal(scope("write","external/new.html"),"blocked");
  assert.equal(scope("write",".git/new.js"),"blocked");
  assert.equal(scope("write","installer.command"),"blocked");
  assert.equal(scope("bash","."),"blocked");

  const events={}; let policy="duet_job", approvals=0;
  const ctx={cwd:root,mode:"rpc",sessionManager:{getSessionId:()=>"test"},
    ui:{select:()=>policy,confirm:()=>{approvals++;return false;}}};
  installPolicy({on:(name,fn)=>{events[name]=fn;}});
  assert.match((await events.before_agent_start({systemPrompt:""},ctx)).systemPrompt,/independent Duet/);
  assert.equal(await events.tool_call({toolName:"write",input:{path:"index.html"}},ctx),undefined);
  for(const toolName of ["bash","desktop_action","ego_browser","publish"]) {
    assert.equal((await events.tool_call({toolName,input:{}},ctx)).block,true);
  }
  assert.equal(approvals,0);
  assert.equal((await events.tool_call({toolName:"write",input:{path:"../other/notes.txt"}},ctx)).block,true);
  assert.equal(approvals,1);
  policy="duet_job_manual";
  await events.before_agent_start({systemPrompt:""},ctx);
  assert.equal((await events.tool_call({toolName:"write",input:{path:"index.html"}},ctx)).block,true);
  assert.equal(approvals,2);
});
