// Piri native tool bridge for the PI coding agent (RPC mode).
// Adapted from Oregairu Service's native-tools.mjs: every tool call is forwarded to the
// macOS app through the extension UI "input" channel and answered by Swift.
import { Type } from "typebox";
import { StringEnum } from "@earendil-works/pi-ai";

const rpcPrefix = "oregairu-native-tool:";
const nativeTimeout = 120_000;

async function requestNative(ctx, name, args, signal) {
  if (ctx.mode !== "rpc") throw new Error("Plaude native tools are available in the macOS app.");
  const value = await ctx.ui.input(rpcPrefix + JSON.stringify({ name, args }), "", { signal, timeout: nativeTimeout });
  if (!value) throw new Error("The macOS app cancelled or timed out this action.");
  return JSON.parse(value);
}

// Swift owns the single tool catalog and passes JSON Schema through PIRI_TOOLS.
function toTypeBox(schema) {
  const options = schema.description ? { description: schema.description } : {};
  switch (schema.type) {
    case "object": {
      const required = new Set(schema.required ?? []);
      const properties = {};
      for (const [key, value] of Object.entries(schema.properties ?? {})) {
        const converted = toTypeBox(value);
        properties[key] = required.has(key) ? converted : Type.Optional(converted);
      }
      return Type.Object(properties, { ...options, additionalProperties: false });
    }
    case "string":
      return Array.isArray(schema.enum) ? { ...StringEnum(schema.enum), ...options } : Type.String(options);
    case "number":
      return Type.Number(options);
    case "boolean":
      return Type.Boolean(options);
    default:
      return Type.Any(options);
  }
}

function configureTurnContext(pi) {
  const start = "<turn_context>\n";
  const end = "\n</turn_context>\n\n";
  let current = "";
  pi.on("input", event => {
    if (event.source !== "rpc") return;
    current = "";
    let text = event.text;
    if (text.startsWith(start)) {
      const boundary = text.indexOf(end, start.length);
      if (boundary >= 0) {
        try {
          const context = JSON.parse(text.slice(start.length, boundary));
          if (typeof context === "string") {
            current = context;
            text = text.slice(boundary + end.length);
          }
        } catch {}
      }
    }
    if (text !== event.text) return { action: "transform", text };
  });
  pi.on("context", event => {
    const currentUser = event.messages.findLastIndex(message => message.role === "user");
    if (currentUser < 0) return;
    const isDesktop = message => message.role === "toolResult" &&
      ["desktop_app", "desktop_observe", "desktop_action", "local_files"].includes(message.toolName);
    const hasFrameMarker = (message, marker) => isDesktop(message) && Array.isArray(message.content)
      && message.content.some(block => block.type === "text" && block.text.includes(marker));
    const isEgo = message => message.role === "toolResult" && message.toolName === "ego_browser";
    const frameHeader = "【当前窗口画面】\n";
    const boundary = event.messages.findLastIndex((message, index) => index > currentUser &&
      (hasFrameMarker(message, frameHeader) || hasFrameMarker(message, "【当前窗口画面已失效】\n")));
    const viewport = boundary >= 0 && hasFrameMarker(event.messages[boundary], frameHeader) ? boundary : -1;
    const latestEgo = event.messages.findLastIndex((m, i) => i > currentUser && isEgo(m));
    const snapHeader = "\n\n【Ego 语义快照";
    let changed = false;
    const messages = event.messages.map((message, index) => {
      if (index === currentUser && current) {
        const text = `${start}${current}${end}`;
        changed = true;
        const content = typeof message.content === "string" ? text + message.content : [{ type: "text", text }, ...message.content];
        return { ...message, content };
      }
      // Fold obsolete Ego semantic @ref trees once a newer Ego step or user turn supersedes them.
      if (isEgo(message) && (index < currentUser || index < latestEgo) && Array.isArray(message.content)) {
        let foldedEgo = false;
        const nextBlocks = message.content.map(block => {
          if (block.type !== "text" || typeof block.text !== "string") return block;
          const markerIdx = block.text.indexOf(snapHeader);
          if (markerIdx < 0) return block;
          foldedEgo = true;
          return { ...block, text: block.text.slice(0, markerIdx) + "\n\n[旧页面语义快照已折叠]" };
        });
        if (foldedEgo) {
          changed = true;
          return { ...message, content: nextBlocks };
        }
      }
      if (index !== viewport && hasFrameMarker(message, frameHeader)) {
        changed = true;
        const content = message.content.flatMap(block => {
          if (block.type === "image") return [];
          const start = block.type === "text" ? block.text.indexOf(frameHeader) : -1;
          return [start < 0 ? block : { ...block, text: block.text.slice(0, start) + "[旧窗口画面已折叠]" }];
        });
        return { ...message, content };
      }
      // Earlier window pixels are stale after a newer observation; keep receipts only.
      const stale = isDesktop(message) && (index < currentUser || index < viewport);
      if (!stale || !Array.isArray(message.content) || !message.content.some(b => b.type === "image")) return message;
      changed = true;
      const content = message.content.filter(b => b.type !== "image");
      return { ...message, content: content.length ? content : [{ type: "text", text: "[Earlier screenshot]" }] };
    });
    if (changed) return { messages };
  });
}

export default function (pi) {
  configureTurnContext(pi);
  let tools = [];
  try { tools = JSON.parse(process.env.PIRI_TOOLS ?? "[]"); } catch { tools = []; }
  for (const tool of tools) {
    pi.registerTool({
      name: tool.name,
      label: tool.label,
      description: tool.description,
      parameters: toTypeBox(tool.parameters),
      executionMode: "sequential",
      async execute(_id, args, signal, _onUpdate, ctx) {
        const result = await requestNative(ctx, tool.name, args, signal);
        const content = [{ type: "text", text: result.text || "The macOS app returned no result." }];
        if (result.image && result.imageMIME) content.push({ type: "image", mimeType: result.imageMIME, data: result.image });
        return { content, details: {}, isError: !result.ok };
      },
    });
  }
}
