import test from "node:test";
import assert from "node:assert/strict";
import install from "../../Resources/RuntimeBridge/plaude-pi-transcript.mjs";

test("structured deltas are saved as text without changing other blocks or later replies", () => {
    const handlers = new Map();
    install({ on: (event, handler) => handlers.set(event, handler) });
    const emit = (event, data) => handlers.get(event)(data);
    const message = { role: "assistant", timestamp: 42, content: [
        { type: "thinking", thinking: "reasoning" },
        { type: "text", text: "第一[object Object],[object Object]完。最终追加" },
        { type: "toolCall", id: "tool" }
    ] };
    emit("message_start", { message });
    const delta = delta => emit("message_update", {
        message, assistantMessageEvent: { type: "text_delta", contentIndex: 1, delta }
    });
    delta("第一");
    delta([{ type: "output_text", text: "段" }, { type: "image", text: "ignore" }]);
    delta("完。");
    const fixed = emit("message_end", { message }).message;
    assert.equal(fixed.content[1].text, "第一段完。最终追加");
    assert.equal(fixed.timestamp, 42);
    assert.equal(fixed.content[0], message.content[0]);
    assert.equal(fixed.content[2], message.content[2]);
    assert.match(message.content[1].text, /object Object/);
    emit("message_start", { message });
    assert.equal(emit("message_end", { message }), undefined);
});
