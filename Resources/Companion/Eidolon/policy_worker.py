"""JSON-lines boundary for the upstream state machine; no ASR, model or network."""
import sys
# Imported policy modules also live in the sealed application bundle. Set this
# before those imports, rather than after Python has already cached them.
sys.dont_write_bytecode = True
import dataclasses
import json
from native_turns import NativeCallTurns
from reach_out_policy import assess

EVENTS = frozenset({
    "user_started_talking", "user_heard", "user_said", "user_typed",
    "turn_started", "reply_delta", "segment_complete", "reply_recorded",
    "reply_ended", "reply_dropped", "follow_on_missed", "voice_started",
    "voice_stopped", "call_ending", "text_only_switched", "application_event",
})


def serve(lines, emit):
    taking = NativeCallTurns(text_only=False)
    for line in lines:
        request = {}
        try:
            if len(line) > 128 * 1024:
                raise ValueError("event_too_large")
            request = json.loads(line)
            event = request["event"]
            if event == "reset":
                taking = NativeCallTurns(text_only=request.get("textOnly", False))
                result = []
            elif event == "reach_out":
                emit({"id": request["id"], "schedule": assess(request["data"])})
                continue
            elif event in EVENTS:
                result = getattr(taking, event)(*request.get("args", []))
            else:
                raise ValueError("unknown_event")
            emit({"id": request["id"], "commands": [
                {"type": type(command).__name__, **dataclasses.asdict(command)} for command in result
            ]})
        except Exception:
            emit({"id": request.get("id", 0), "error": "invalid_policy_event"})


if __name__ == "__main__":
    def emit(value):
        print(json.dumps(value, ensure_ascii=False), flush=True)
    serve(sys.stdin, emit)
