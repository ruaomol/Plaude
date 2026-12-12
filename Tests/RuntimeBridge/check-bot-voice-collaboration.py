#!/usr/bin/env python3
"""Run the production room router on a disposable roster, with no model or real recipients."""
import importlib.util
from pathlib import Path
import sys

p=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[2]/"Resources/RuntimeBridge/pi_bridge.py"
spec=importlib.util.spec_from_file_location("plaude_rooms",p)
router=importlib.util.module_from_spec(spec);spec.loader.exec_module(router)
router.save_bots=lambda value: None
room={"id":"room","revision":"r1","name":"Fixture","leadID":"a","memberIDs":["a","b"],"events":[],"tasks":[]}
value={"rooms":[room],"bots":[{"id":"a","name":"Alpha"},{"id":"b","name":"Beta"},{"id":"c","name":"NotInRoom"}]}
def call(action,**extra):return router.room_operation(value,action,{"room_id":"room","room_revision":"r1",**extra})
start=call("message",request_id="voice:one",text="@Alpha @Beta 各自整理自己的部分。")
assert start["accepted"] and {t["targetID"] for t in start["dispatch"]}=={"a","b"}
retry=call("message",request_id="voice:one",text="@Alpha @Beta 各自整理自己的部分。")
assert "dispatch" not in retry and len(room["tasks"])==2
other=call("message",request_id="typed:separate",text="Ordinary room work")
other_id=other["dispatch"][0]["id"]
assert call("stop",voice_request_id="voice:stale")=={"stopped":[]}
stopped=call("stop",voice_request_id="voice:one")
assert set(stopped["stopped"])=={t["id"] for t in start["dispatch"]}
assert next(t for t in room["tasks"] if t["id"]==other_id)["status"]=="running"
print("PASS: exact group recipients, idempotent handoff, scoped cancellation, unrelated work preserved")
