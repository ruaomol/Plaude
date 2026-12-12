// Adapted from pi-web-access 0.48.0 (MIT, Nico Bailon). See SOURCE.json.
import { isIP } from "node:net";

const exaTool = "web_search_exa";
const maxBytes = 512 * 1024;
const oneLine = (s, max) => typeof s === "string"
    ? s.replace(/[\s\x00-\x1f\x7f-\x9f]+/g, " ").trim().slice(0, max) : "";

// Exa may answer with JSON-RPC over SSE or a single JSON object.
export function parseExa(body) {
    let parsed;
    for (const line of body.split("\n")) {
        if (!line.startsWith("data:")) continue;
        try {
            const candidate = JSON.parse(line.slice(5).trim());
            if (candidate?.result || candidate?.error) {
                parsed = candidate;
                break;
            }
        } catch { /* skip event-stream keepalives */ }
    }
    if (!parsed) parsed = JSON.parse(body);
    const result = parsed?.result;
    if (parsed?.error || !result || result.isError || result._meta?.["ai.exa/rateLimited"]) {
        throw new Error("Exa search unavailable or rate limited");
    }
    const rows = [];
    for (const item of result.content ?? []) {
        if (item?.type !== "text" || typeof item.text !== "string") continue;
        const text = item.text.trim();
        if (text.startsWith("{")) {
            const data = JSON.parse(text);
            if (Array.isArray(data.results)) rows.push(...data.results);
            continue;
        }
        // Keep title, URL and date in the header. Page text may itself contain metadata.
        for (const block of text.split(/(?=^Title: )/m)) {
            const marker = /^(?:Text: |Highlights:[ \t]*\r?\n)/m.exec(block);
            const header = block.slice(0, marker?.index ?? block.length);
            const url = header.match(/^URL: (.+)/m)?.[1]?.trim();
            if (!url) continue;
            rows.push({
                title: header.match(/^Title: (.+)/m)?.[1], url,
                publishedDate: header.match(/^Published: (.+)/m)?.[1],
                text: marker ? block.slice(marker.index + marker[0].length).trim().replace(/\n---\s*$/, "") : "",
            });
        }
    }
    if (!rows.length) throw new Error("Exa returned no parseable results");
    return rows;
}

async function request(url, headers, args, signal) {
    const response = await fetch(url, {
        method: "POST", redirect: "error", credentials: "omit", signal,
        headers: { "Content-Type": "application/json", ...headers },
        body: JSON.stringify(args)
    });
    if (!response.ok || !response.body || Number(response.headers.get("content-length")) > maxBytes) {
        await response.body?.cancel();
        throw new Error("Search service unavailable");
    }
    const chunks = [];
    let bytes = 0;
    for await (const chunk of response.body) {
        bytes += chunk.length;
        if (bytes > maxBytes) throw new Error("Search response too large");
        chunks.push(chunk);
    }
    return Buffer.concat(chunks).toString("utf8");
}

async function exa(query, limit, signal) {
    return parseExa(await request("https://mcp.exa.ai/mcp?tools=" + exaTool, {
        Accept: "application/json, text/event-stream", "x-exa-source": "plaude"
    }, {
        jsonrpc: "2.0", id: 1, method: "tools/call",
        params: { name: exaTool, arguments: { query, numResults: limit } }
    }, signal));
}

async function keenable(query, limit, signal) {
    const response = await request("https://api.keenable.ai/v1/search/public", {
        Accept: "application/json", "X-Keenable-Title": "Plaude"
    }, { query, max_results: limit, snippet_max_length: 500 }, signal);
    return JSON.parse(response).results;
}

export async function search(query, limit, signal) {
    for (const [provider, run] of [["Exa", exa], ["Keenable", keenable]]) {
        signal.throwIfAborted();
        try {
            const deadline = AbortSignal.any([signal, AbortSignal.timeout(10000)]);
            const entries = await run(query, limit, deadline);
            const results = [], seen = new Set();
            for (const entry of entries) {
                if (typeof entry?.url !== "string") continue;
                let url;
                try { url = new URL(entry.url); } catch { continue; }
                const host = url.hostname.replace(/\.$/, "");
                if (!["http:", "https:"].includes(url.protocol) || url.username || url.password ||
                    !host.includes(".") || isIP(host) || /\.(localhost|local|internal|lan|arpa|home|onion)$/.test(host) ||
                    url.href.length > 2048 || seen.has(url.href)) continue;
                seen.add(url.href);
                const date = oneLine(entry.publishedDate, 40);
                results.push({
                    title: oneLine(entry.title, 200) || url.hostname,
                    url: url.href,
                    published: date === "N/A" ? "" : date,
                    snippet: oneLine(entry.snippet || entry.text || entry.description || entry.highlights?.join(" "), 500),
                });
                if (results.length >= limit) break;
            }
            if (results.length || entries.length === 0) return { provider, results };
        } catch {
            signal.throwIfAborted();
        }
    }
    throw new Error("Web search failed. Both Exa and Keenable are unavailable or rate limited. No results verified.");
}
