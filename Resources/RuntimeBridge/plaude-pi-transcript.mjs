// Recover structured text carried by compatible providers before Pi saves
// its coerced message. Keep other providers, content blocks and roles intact.
const visibleText = value => typeof value === "string" ? value : Array.isArray(value)
    ? value.map(part => typeof part === "string" ? part :
        ["text", "output_text"].includes(part?.type) && typeof part.text === "string" ? part.text : "").join("")
    : "";
const coercedPart = part => part == null ? "" : Array.isArray(part) ? part.map(coercedPart).join(",")
    : typeof part === "object" ? "[object Object]" : String(part);

export default function plaudePiTranscript(pi) {
    const blocks = new Map();
    pi.on("message_start", ({ message }) => {
        if (message.role === "assistant") blocks.clear();
    });
    pi.on("message_update", ({ message, assistantMessageEvent: change }) => {
        if (message.role !== "assistant" || change?.type !== "text_delta") return;
        const index = change.contentIndex ?? 0;
        const block = blocks.get(index) ?? { text: "", raw: "", structured: false };
        block.text += visibleText(change.delta);
        block.raw += coercedPart(change.delta);
        block.structured ||= Array.isArray(change.delta);
        blocks.set(index, block);
    });
    pi.on("message_end", ({ message }) => {
        if (message.role !== "assistant" || !Array.isArray(message.content)) return;
        let changed = false;
        const content = message.content.map((part, index) => {
            if (part?.type !== "text") return part;
            const recovered = blocks.get(index);
            if (Array.isArray(part.text)) {
                changed = true;
                return { ...part, text: visibleText(part.text) };
            }
            if (recovered?.structured && recovered.raw.includes("[object Object]") &&
                typeof part.text === "string" && part.text.startsWith(recovered.raw)) {
                changed = true;
                return { ...part, text: recovered.text + part.text.slice(recovered.raw.length) };
            }
            return part;
        });
        blocks.clear();
        if (changed) return { message: { ...message, content } };
    });
}
