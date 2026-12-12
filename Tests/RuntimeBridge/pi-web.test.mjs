import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import web from "../../Resources/RuntimeBridge/plaude-web.mjs";
import { parseExa } from "../../Resources/RuntimeBridge/WebTools/search.mjs";

const root = fileURLToPath(new URL("../../Resources/RuntimeBridge/", import.meta.url));
const tools = {};
web({ registerTool: tool => { tools[tool.name] = tool; } });
const search = (args, signal) => tools.web_search.execute("search", args, signal);
const extract = (args, signal) => tools.web_extract.execute("extract", args, signal);
const exa = text => JSON.stringify({ result: { content: [{ type: "text", text }] } });

test("Exa JSON and SSE records preserve the actual URL, source date and highlights", () => {
    const lines = "Title: Pi\nURL: https://pi.dev/\nPublished: 2026-12-01\nHighlights:\nPi docs\nPublished: 1900\n---";
    assert.deepEqual(parseExa("event: message\ndata: " + exa(lines)), [
        { title: "Pi", url: "https://pi.dev/", publishedDate: "2026-12-01", text: "Pi docs\nPublished: 1900" }
    ]);
    const results = [{ title: "Tools", url: "https://pi.dev/" }];
    assert.deepEqual(parseExa(exa(JSON.stringify({ results }))), results);
    assert.throws(() => parseExa('{"result":{"_meta":{"ai.exa/rateLimited":true}}}'));
});

test("search uses only bounded keyless POST requests, deduplicates and falls back on failure", async t => {
    const visited = [];
    t.mock.method(globalThis, "fetch", async (url, opts) => {
        visited.push(new URL(url).host);
        assert.equal(opts.redirect, "error");
        assert.equal(opts.credentials, "omit");
        assert.equal(opts.method, "POST");
        assert.ok(!opts.headers.Authorization);
        if (visited.length === 1) return new Response("x".repeat(530000));
        return Response.json({ results: [
            { url: "file:///tmp/non-web" }, { url: "https://user:pass@example.org" },
            { url: "http://127.0.0.1" }, { url: "https://printer.local/" },
            { title: "A", url: "https://example.org", snippet: "a".repeat(900) },
            { title: "B", url: "https://example.org/" }
        ] });
    });
    const { details } = await search({ query: "public query" });
    assert.deepEqual(visited, ["mcp.exa.ai", "api.keenable.ai"]);
    assert.equal(details.provider, "Keenable");
    assert.equal(details.results.length, 1);
    assert.equal(details.results[0].snippet.length, 500);
});

test("abort and malformed inputs never start a search or page load", async () => {
    await assert.rejects(search({ query: " " }));
    await assert.rejects(search({ query: "Pi", limit: 999 }));
    await assert.rejects(search({ query: "Pi" }, AbortSignal.abort()), { name: "AbortError" });
    await assert.rejects(extract({ url: "https://example.org" }, AbortSignal.abort()), { name: "AbortError" });
    await assert.rejects(extract({ url: "https://example.org", offset: -1 }));
});

test("the actual page reader refuses credentials, local networks and reserved addresses", async () => {
    for (const url of ["file:///tmp/a", "http://0x7f000001", "https://[::ffff:127.0.0.1]/",
        "https://[::1]", "https://198.18.0.1/", "http://169.254.169.254/", "https://a.local",
        "http://10.0.0.1/", "https://user@example.org", "https://example.org:1234"]) {
        await assert.rejects(extract({ url }), /refused|Only public/);
    }
});

test("the reader checks redirected DNS again and extracts focused article sections", () => {
    execFileSync("python3", ["-IBS", "-c", String.raw`
from unittest.mock import patch, MagicMock
import runpy, sys
mod = runpy.run_path(sys.argv[1])
with patch("socket.getaddrinfo", return_value=[(0,0,0,0,("127.0.0.1",0)),(0,0,0,0,("1.1.1.1",0))]):
    try: mod["destination"]("https://example.org")
    except ValueError as exc: assert "refused" in str(exc)
    else: raise AssertionError("mixed private/public records")
response = MagicMock(status=302)
response.getheader.return_value = "http://127.0.0.1/after"
with patch("socket.create_connection") as connect, patch("http.client.HTTPConnection.getresponse") as get:
    get.return_value.__enter__.return_value = response
    try: mod["fetch"]("http://1.1.1.1/start")
    except ValueError as exc: assert "refused" in str(exc)
    else: raise AssertionError("followed private redirect")
    assert connect.call_count == 1
article = "<title>Read</title><nav>junk</nav><main><p>A&amp;B<script>junk</script></p><p>CD</p></main>junk"
reader = mod["extract"]
with patch.dict(reader.__globals__, {"fetch": lambda url: (url, "text/html", article)}):
    page = reader("https://example.org", 0, 3)
    assert page["text"] == "A&B" and page["nextOffset"] == 3 and page["title"] == "Read"
    page = reader("https://example.org", 3, 3)
    assert page["text"] == "\nCD" and page["nextOffset"] is None
`, join(root, "WebTools/extract.py")]);
});

test("real Pi registers both tools with no model account, optional live invocation", t => {
    const live = process.env.PLAUDE_TEST_WEB === "1";
    const pi = process.env.PLAUDE_PI_EXECUTABLE || join(homedir(), "Library/Application Support/Plaude/Runtime/bin/pi");
    if (!existsSync(pi) && !live) return t.skip("Pi CLI unavailable");
    const home = mkdtempSync(join(tmpdir(), "pi-web-"));
    try {
        const fixture = join(home, "fixture.mjs");
        writeFileSync(fixture, `
import { createAssistantMessageEventStream } from "@earendil-works/pi-ai";
export default function(pi) {
    pi.registerProvider("webtest", {
        name: "Offline fixture", baseUrl: "http://127.0.0.1:1", apiKey: "test", api: "webtest",
        models: [{id: "local", name: "Local", input: ["text"], reasoning: false, contextWindow: 32768, maxTokens: 512,
                  cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0}}],
        streamSimple(model, context) {
            const stream = createAssistantMessageEventStream();
            const first = context.messages.at(-1).role === "user";
            const active = pi.getActiveTools();
            const content = first && ${live} ? [
                { type: "toolCall", id: "s1", name: "web_search", arguments: { query: "Pi coding agent skills documentation", limit: 3 } },
                { type: "toolCall", id: "e1", name: "web_extract", arguments: { url: "https://docs.pi.dev/latest/skills", maxChars: 500 } }
            ] : [{ type: "text", text: JSON.stringify(active) }];
            const message = {role: "assistant", api: model.api, provider: model.provider, model: model.id,
                timestamp: Date.now(), content, stopReason: content.length > 1 ? "toolUse" : "stop",
                usage: {input: 1, output: 1, totalTokens: 2, cacheRead: 0, cacheWrite: 0,
                    cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0}}};
            queueMicrotask(() => {
                stream.push({type: "start", partial: {...message, content: []}});
                stream.push({type: "done", reason: message.stopReason, message}); stream.end();
            });
            return stream;
        }
    });
}
`);
        const out = execFileSync(resolve(pi), ["--offline", "--no-session", "--no-context-files",
            "--no-extensions", "--no-mcp", "--no-skills", "--mode", "json",
            "-e", join(root, "plaude-web.mjs"), "-e", fixture, "--tools", "+find,+ls,+grep",
            "--model", "webtest/local", "-p", "test"], {
            cwd: home, env: { PATH: process.env.PATH, HOME: home, PI_CODING_AGENT_DIR: home },
            encoding: "utf8", timeout: 45000
        });
        const events = out.trim().split("\n").map(line => JSON.parse(line));
        const end = events.findLast(event => event.type === "message_end");
        const active = JSON.parse(end.message.content[0].text);
        for (const name of ["read", "bash", "edit", "write", "web_search", "web_extract", "find", "ls", "grep"]) assert.ok(active.includes(name), name);
        if (live) {
            const runs = events.filter(e => e.type === "tool_execution_end");
            assert.equal(runs.length, 2);
            for (const e of runs) {
                assert.equal(e.isError, false, JSON.stringify(e.result));
                assert.match(e.result.content[0].text, /https:\/\//);
                console.log(e.toolName, e.result.details.provider ?? "Direct", e.result.details.url ?? e.result.details.results[0].url);
            }
        }
    } finally {
        rmSync(home, { recursive: true, force: true });
    }
});
