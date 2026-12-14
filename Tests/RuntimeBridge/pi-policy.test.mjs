import assert from "node:assert/strict";
import test from "node:test";
import plaudePolicy, { installPolicy } from "../../Resources/RuntimeBridge/plaude-policy.mjs";

function fixture(mode, answer) {
    let session = "first";
    const handlers = {}, requests = [];
    plaudePolicy({ on: (name, handler) => { handlers[name] = handler; } });
    const ctx = {
        sessionManager: { getSessionId: () => session },
        ui: {
            setStatus: (key, id) => assert.deepEqual([key, id], ["plaude-policy-v1", session]),
            select: async title => { assert.equal(title, "plaude-policy-v1:" + session); return mode; },
            confirm: async (title, message) => {
                requests.push([title, JSON.parse(message)]);
                return answer;
            }
        }
    };
    handlers.session_start({},ctx);
    return {
        requests, start: () => handlers.before_agent_start({systemPrompt:"base"},ctx),
        invoke: (toolName, path = "test") => handlers.tool_call({toolName,input:{path}},ctx),
        change: () => { session = "another"; },
        end: () => handlers.agent_end()
    };
}
test("smart permits only the four Pi inspection tools without approval", async () => {
    const run = fixture("smart",false);
    await run.start();
    for (const name of ["read", "ls", "grep", "find"]) assert.equal(await run.invoke(name),undefined);
    for (const name of ["bash", "edit", "write", "mcp", "custom"]) assert.equal((await run.invoke(name)).block,true);
    assert.equal(run.requests.length,5);
});
test("manual confirms each call and accepts only a boolean true", async () => {
    for (const answer of [true,false,undefined,"true"]) {
        const run = fixture("manual",answer);
        await run.start();
        for (const name of ["read","read","edit"]) assert.equal((await run.invoke(name))?.block,answer === true ? undefined : true);
        assert.equal(run.requests.length,3);
    }
});
test("plan changes only the system prompt and blocks writes without offering an override", async () => {
    const run = fixture("plan",true);
    assert.match((await run.start()).systemPrompt,/read-only planning/);
    assert.equal(await run.invoke("read"),undefined);
    for (const name of ["write","edit","bash","unknown"]) assert.equal((await run.invoke(name)).block,true);
    assert.equal(run.requests.length,0);
});
test("bypass is scoped to the exact active session and turn, missing policy is closed", async () => {
    const run = fixture("off",false);
    assert.equal((await run.invoke("read")).block,true);
    await run.start();
    assert.equal(await run.invoke("write"),undefined);
    run.change();
    assert.equal((await run.invoke("write")).block,true);
    await run.start(); run.end();
    assert.equal((await run.invoke("write")).block,true);
    const bad = fixture("unrecognized",true);
    await bad.start();
    assert.equal((await bad.invoke("read")).block,true);
});

import { mkdtempSync, mkdirSync, rmSync, writeFileSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

function dailyFixture(t, decisions = []) {
    const cwd = mkdtempSync(join(tmpdir(), "pi-policy-test-"));
    t.after(() => rmSync(cwd,{ recursive:true, force:true }));
    mkdirSync(join(cwd,"elsewhere"));
    writeFileSync(join(cwd,"existing.md"), "original");
    symlinkSync(join(cwd, "elsewhere"), join(cwd, "alias"));
    const handlers = {}, batches = [], singles = [], repeats = [];
    let session = "active";
    plaudePolicy({ on: (name, handler) => { handlers[name] = handler; } });
    const ctx = { cwd, sessionManager: { getSessionId: () => session }, ui: {
        setStatus: () => {},
        async select(title, options) {
            if (title === "plaude-policy-v1:" + session) return "daily";
            if (title.startsWith("plaude-repeat-command-v1:")) {
                assert.deepEqual(options, ["allow_once","allow_repeat","reject_once"]);
                repeats.push(JSON.parse(title.slice("plaude-repeat-command-v1:".length)).input);
                return "reject_once";
            }
            assert.deepEqual(options, ["allow_once","allow_batch","reject_once"]);
            batches.push(JSON.parse(title.slice("plaude-batch-v1:".length)));
            return decisions.shift();
        },
        async confirm(title) { singles.push(title); return false; }
    }};
    handlers.session_start({},ctx);
    const call = (toolName,input) => handlers.tool_call({ toolName, input },ctx);
    return { cwd, call, singles, batches, repeats,
        start: () => handlers.before_agent_start({systemPrompt:"base"},ctx),
        change: () => { session = "different"; },
        end: () => handlers.agent_end(),
        write: path => call("write",{path,content:"small"}),
        add: () => call("edit",{path:"existing.md",edits:[{oldText:"original",newText:"original text"}]})
    };
}

test("daily Chat allows ordinary reads and safe additions; scope is operation, directory and turn", async t => {
    const run = dailyFixture(t, ["allow_batch","reject_once","allow_batch","reject_once"]);
    await run.start();
    for (const name of ["read","grep","web_search","web_extract"]) {
        assert.equal(await run.call(name,{ path:"existing.md" }),undefined);
    }
    for (let i=0; i<3; i++) assert.equal(await run.add(), undefined);
    assert.equal(run.batches.length,0);
    for (const value of await Promise.all([run.add(),run.add(),run.add()])) assert.equal(value,undefined);
    assert.equal(run.batches.length,1);
    assert.equal(run.batches[0].scope,"append");
    assert.equal((await run.write("report.md")).block,true);
    assert.equal(await run.write("report2.txt"),undefined);
    assert.equal(await run.write("report3.csv"),undefined);
    assert.equal((await run.write("elsewhere/report4.md")).block,true);
    assert.equal(run.batches.length,4);
    run.end();
    assert.equal((await run.add()).block,true);
    await run.start();
    for (let i=0; i<3; i++) assert.equal(await run.add(),undefined);
    assert.equal((await run.add()).block,true);
    assert.equal(run.batches.length,5);
    run.change();
    assert.equal((await run.write("orphan.md")).block,true);
});

test("daily Chat asks separately about sensitive access, deletion, overwrite and executable content", async t => {
    const run = dailyFixture(t, ["allow_batch"]);
    await run.start();
    for (let i=0; i<5; i++) assert.equal(await run.write("new" + i + ".txt"),undefined);
    assert.equal(run.batches.length,1);
    const actions = [
        ["read",{path:"@.env"}],["read",{path:"~/.ssh/id_rsa"}],["write",{path:"existing.md",content:"replace"}],
        ["write",{path:"new.md",content:"a".repeat(32769)}], ["write",{path:"../outside.md",content:"x"}],
        ["write",{path:"alias/link.md",content:"x"}], ["write",{path:".git/hooks/new.md",content:"x"}],
        ["write",{path:"startup.js",content:"x"}], ["edit",{path:"existing.md",edits:[{oldText:"original",newText:""}]}],
        ["delete",{path:"existing.md"}], ["bash",{command:"ls; echo other"}], ["bash",{command:"node run.js"}]
    ];
    for (const [name,input] of actions) assert.equal((await run.call(name,input))?.block,true,name);
    assert.equal(run.singles.length,actions.length-2);
    assert.deepEqual(run.repeats.map(item=>item.command),["ls; echo other","node run.js"]);
    assert.equal(await run.call("bash",{command:"pwd"}),undefined);
});

test("a late batch answer cannot approve the next turn or a switched session", async t => {
    let respond;
    const waiting = new Promise(resolve => { respond = resolve; });
    const run = dailyFixture(t, [waiting]);
    await run.start();
    for (let i=0; i<3; i++) await run.add();
    const pending = run.add();
    await new Promise(resolve => setImmediate(resolve));
    run.end();
    await run.start();
    respond("allow_batch");
    assert.equal((await pending).block,true);
});

const voiceRequest = "打开桌面的网易云音乐去每日推荐点一首日文歌";
function musicFixture(mode = "daily_voice", onRun = () => {}) {
    const handlers = {}, runs = [], approvals = [];
    const ctx = { cwd: process.cwd(), sessionManager: { getSessionId: () => "voice" },
        ui: { select: async () => mode, confirm: async name => { approvals.push(name); return false; } } };
    installPolicy({ on: (name, fn) => { handlers[name] = fn; } }, async (file, args) => {
        runs.push([file, args]);
        await onRun(handlers);
    });
    return { runs, approvals, start: prompt => handlers.before_agent_start({prompt, systemPrompt: "base"}, ctx),
        invoke: (toolName,input) => handlers.tool_call({toolName,input}, ctx),
        shell: () => handlers.tool_call({toolName:"bash", input:{command:"open -a NeteaseMusic"}}, ctx) };
}

test("voice text alone cannot launch an app or bypass approval", async () => {
    const f = musicFixture();
    await f.start(voiceRequest);
    assert.equal(f.runs.length, 0);
    assert.equal((await f.shell()).block, true);
    assert.deepEqual(f.approvals, ["plaude-tool-v1:bash"]);
});

test("voice permits ordinary reads and public web but not daily Chat writes, terminal or clicks", async () => {
    const f = musicFixture();
    await f.start("查看公开信息");
    for (const tool of ["read", "web_search", "web_extract"])
        assert.equal(await f.invoke(tool, {path:"notes.txt"}), undefined);
    for (const [tool,input] of [["write",{path:"voice-new-note.txt",content:"ok"}],
        ["edit",{path:"notes.txt"}], ["bash",{command:"pwd"}], ["click",{}], ["read",{path:".env"}]])
        assert.equal((await f.invoke(tool,input)).block, true);
    assert.equal(f.approvals.length, 5);
    assert.equal(f.runs.length, 0);
});

test("voice endings in Code planning mode do not change the read-only policy", async () => {
    const run = fixture("plan:call",true);
    assert.match((await run.start()).systemPrompt,/read-only planning/);
    assert.equal(await run.invoke("end_voice_call"),undefined);
    assert.equal((await run.invoke("write")).block,true);
    assert.equal((await run.invoke("bash")).block,true);
    assert.equal(run.requests.length,0);
});

test("only the bundled design skill is a read-only exception for Duet background jobs", async () => {
    const path = fileURLToPath(new URL("../../Resources/RuntimeBridge/skills/plaude-artifact-design/SKILL.md", import.meta.url));
    const job = fixture("duet_job", true);
    assert.ok((await job.start()).systemPrompt.includes(JSON.stringify(path)));
    assert.equal(await job.invoke("read", path), undefined);
    for (const tool of ["write", "edit", "ls", "grep", "bash"])
        assert.equal((await job.invoke(tool, path)).block, true);
    assert.equal((await job.invoke("read", join(path, "..", "private.md"))).block, true);
    assert.equal(job.requests.length, 0);
    const chat = fixture("smart", false);
    assert.equal(await chat.start(), undefined);
});

test("shell repeat requires an explicit choice for the exact command, directory, timeout and active turn", async t => {
    const cwd = mkdtempSync(join(tmpdir(), "pi-repeat-"));
    t.after(() => rmSync(cwd, {recursive:true,force:true}));
    const sub=join(cwd,"elsewhere");mkdirSync(sub);
    const handlers={}, prompts=[];
    const decisions=["allow_repeat","reject_once","reject_once","reject_once","allow_once","reject_once"];
    plaudePolicy({on(name,handler){ handlers[name]=handler; }});
    let id="first";
    const ctx={cwd,sessionManager:{getSessionId:()=>id},ui:{
        setStatus(){},
        async select(title, options) {
            if(title==="plaude-policy-v1:"+id)return "smart";
            assert.deepEqual(options,["allow_once","allow_repeat","reject_once"]);
            prompts.push(JSON.parse(title.split("plaude-repeat-command-v1:")[1]).input);
            return decisions.shift();
        }
    }};
    const begin=()=>handlers.before_agent_start({systemPrompt:"base"},ctx);
    const call=(command,timeout)=>handlers.tool_call({toolName:"bash",input:{command,timeout}},ctx);
    await begin();
    const cmd="printf fixture | tail -1";
    assert.equal(await call(cmd,10),undefined);
    assert.equal(await call(cmd,10),undefined);
    assert.equal(prompts.length,1);
    assert.equal((await call(cmd+" ",10)).block,true);
    assert.equal((await call(cmd,11)).block,true);
    ctx.cwd=sub;
    assert.equal((await call(cmd,10)).block,true);
    ctx.cwd=cwd;
    handlers.agent_end();
    assert.equal((await call(cmd,10)).block,true);
    id="next";await begin();
    assert.equal(await call(cmd,10),undefined);
    assert.equal((await call(cmd,10)).block,true);
    assert.equal(prompts.length,6);
});
