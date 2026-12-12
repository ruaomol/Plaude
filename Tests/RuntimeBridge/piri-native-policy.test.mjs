import test from "node:test";
import assert from "node:assert/strict";
process.env.PLAUDE_PIRI_NATIVE="1";
const {installPolicy} = await import("../../Resources/RuntimeBridge/plaude-policy.mjs");
test("native Piri worker replaces the earlier custom tools and is scoped to local human turn", async()=>{
    const handlers={}, tools=[], confirms=[];
    let mode="daily_voice";
    installPolicy({on:(name,handler)=>{ handlers[name]=handler; },registerTool: t=>tools.push(t)});
    assert.deepEqual(tools,[]);
    const ctx={
        sessionManager:{getSessionId:()=>"piri"},
        ui:{setStatus(){},select:async()=>mode,
            input:async title=>title.includes("-desktop-v1:")?"1ab42f92-a875-43c6-8d48-945460a5630f":"打开桌面说明文件",
            confirm:async title=>{confirms.push(title);return false;}}
    };
    handlers.session_start({},ctx);
    const ready=await handlers.before_agent_start({systemPrompt:"fixture"},ctx);
    assert.match(ready.systemPrompt,/Piri 原生工具/);
    for(const toolName of ["desktop_app","desktop_observe","desktop_action","local_files","ego_browser","media_playback"])
        assert.equal(await handlers.tool_call({toolName,input:{}},ctx),undefined);
    assert.equal((await handlers.tool_call({toolName:"bash",input:{}},ctx)).block,true);
    assert.deepEqual(confirms,[]);
    for (mode of ["desktop", "desktop_off"]) {
        await handlers.before_agent_start({systemPrompt:"fixture"},ctx);
        for (const toolName of ["desktop_app", "desktop_action", "ego_browser"])
            assert.equal(await handlers.tool_call({toolName,input:{}},ctx),undefined);
        assert.equal((await handlers.tool_call({toolName:"bot_voice_work",input:{}},ctx)).block, true);
    }
    for (mode of ["manual","plan","off","daily","smart"]) {
        await handlers.before_agent_start({systemPrompt:"fixture"},ctx);
        assert.equal((await handlers.tool_call({toolName:"ego_browser",input:{}},ctx)).block,true);
    }
    ctx.ui.input = async () => "";
    mode="desktop"; await handlers.before_agent_start({systemPrompt:"fixture"},ctx);
    assert.equal((await handlers.tool_call({toolName:"local_files",input:{}},ctx)).block,true);
    handlers.agent_end();
    assert.equal((await handlers.tool_call({toolName:"desktop_action",input:{}},ctx)).block,true);
});
