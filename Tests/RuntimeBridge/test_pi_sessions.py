"""Check the actual JSONL storage contract with no user data or model provider."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'Resources/RuntimeBridge'))
import pi_bridge as bridge


class PiSessionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.base = Path(directory.name)
        environment = patch.dict(os.environ, XDG_STATE_HOME=str(self.base / 'state'),
                                 PI_CODING_AGENT_SESSION_DIR=str(self.base / 'sessions'))
        environment.start()
        self.addCleanup(environment.stop)

    def seed(self, sid):
        file = Path(bridge.pi_session_file(sid, str(self.base)))
        with file.open('a') as stream:
            stream.write(json.dumps(dict(type='message', message=dict(role='user', content='hello ' + sid))) + '\n')
        return file

    def library(self, action, *ids, **fields):
        return bridge.command(dict(operation='session_library', action=action, ids=list(ids), **fields))

    def test_history_search_archive_and_repeated_delete(self):
        target = self.seed('session-short')
        neighbor = self.seed('session-short-extra')
        self.library('rename', 'session-short', title='Budget')
        self.library('pin', 'session-short')
        self.library('archive', 'session-short')
        self.assertFalse(self.library('list', scope='active', query='budget')['sessions'])
        archived = self.library('list', scope='archived', query='budget')['sessions']
        self.assertEqual([('session-short', True)], [(row['id'], row['pinned']) for row in archived])
        bridge.command(dict(operation='begin', sessionID='session-short', workspace=str(self.base)))
        for _ in range(2):
            self.assertTrue(self.library('delete', 'session-short')['results'][0]['success'])
            self.assertFalse(target.exists())
            self.assertTrue(neighbor.exists())
        self.assertEqual({}, bridge.command(dict(operation='end', sessionID='session-short')))
        self.assertFalse(bridge.state_path('session-short').exists())
        self.assertEqual(['session-short-extra'], self.library('exists','session-short','session-short-extra')['existingIDs'])

    def test_ambiguous_or_foreign_files_survive_partial_batch(self):
        first = self.seed('ambiguous')
        duplicate = first.with_name('duplicate.jsonl')
        duplicate.write_bytes(first.read_bytes())
        valid = self.seed('valid')
        external = self.seed('linked').rename(self.base / 'external.jsonl')
        first.with_name('linked.jsonl').symlink_to(external)
        results = self.library('delete', 'linked', 'valid', 'ambiguous', 'absent')['results']
        self.assertEqual([False, True, False, False], [row['success'] for row in results])
        self.assertTrue(first.exists() and duplicate.exists() and external.exists())
        self.assertFalse(valid.exists())

    def test_bot_profile_survives_edit_and_canonical_requires_owner(self):
        def bots(action, **fields):
            return bridge.command(dict(operation='bots', action=action, **fields))
        bot = bots('create', name='Alice', workspace=str(self.base))['bot']
        sid = bot['sessionID']
        self.assertFalse(self.library('delete',sid)['results'][0]['success'])
        updated = bots('update',bot_id=bot['id'],role='Writer',avatar_color='mint')['bot']
        self.assertEqual('Writer',bots('list')['bots'][0]['role'])
        with self.assertRaises(ValueError):
            bots('clear',bot_id=bot['id'],sessionID=sid,revision=bot['revision'])
        self.assertTrue(Path(bot['sessionFile']).exists())
        cleared = bots('clear',bot_id=bot['id'],sessionID=sid,revision=updated['revision'])['bot']
        self.assertFalse(Path(bot['sessionFile']).exists())
        self.assertNotEqual(sid,cleared['sessionID'])
        self.assertTrue(Path(cleared['sessionFile']).exists())
        bots('delete',bot_id=bot['id'],sessionID=cleared['sessionID'],revision=cleared['revision'])
        self.assertFalse(Path(cleared['sessionFile']).exists())
        self.assertFalse(bots('list')['bots'])


    def test_room_files_bound_to_original_message(self):
        def rpc(action, **fields):
            return bridge.command(dict(operation="bots", action=action, **fields))
        members = [rpc("create", name=name, workspace=str(self.base))["bot"]["id"] for name in ("A","B")]
        room = rpc("group", member_ids=members)["room"]
        scope = dict(room_id=room["id"], room_revision=room["revision"])
        image = dict(type="image", mimeType="image/webp", data="YWJj")
        text = dict(type="resource", resource=dict(uri="file:///note.md", text="你好"))
        fields = dict(**scope, request_id="same", text="hello", blocks=[image,text])
        task, = rpc("message", **fields)["dispatch"]
        self.assertNotIn("dispatch", rpc("message", **fields))
        with self.assertRaises(ValueError):
            rpc("message", **dict(fields, blocks=[image]))
        identity = dict(**scope, task_id=task["id"], member_id=task["targetID"], execution_generation=1)
        first = rpc("room_input", **identity)
        rpc("room_result", **identity, status="deferred")
        rpc("room_retry", **identity)
        again = rpc("room_input", **dict(identity, execution_generation=2))
        self.assertEqual(first, again)
        files = [rpc("attachment", **scope, event_id=again["event_id"], attachment_id=a["attachment_id"])
                 for a in again["attachments"]]
        self.assertEqual((files[0]["mimeType"], files[0]["data_base64"]), ("image/webp", "YWJj"))
        self.assertEqual((files[1]["uri"], files[1]["size"]), ("file:///note.md", 6))
        with self.assertRaises(ValueError):
            rpc("attachment", **scope, event_id="foreign", attachment_id=files[0]["attachment_id"])

    def test_bot_inspector_and_room_attempt_ownership(self):
        def rpc(action, **fields):
            return bridge.command(dict(operation="bots", action=action, **fields))
        a,b = [rpc("create", name=name, workspace=str(self.base))["bot"] for name in ("A","B")]
        memory = rpc("memory", bot_id=a["id"])["memory"]
        self.assertEqual(memory, rpc("memory", bot_id=a["id"])["memory"])
        rpc("memory",bot_id=a["id"],revision=memory["revision"],text="editor")
        self.assertEqual("editor",rpc("memory",bot_id=a["id"])["memory"]["text"])
        with self.assertRaises(ValueError):
            rpc("memory",bot_id=a["id"],revision=memory["revision"],text="stale")
        edited = rpc("update", bot_id=b["id"], revision=b["revision"], pi_model="fixture:test")
        self.assertEqual("fixture:test",edited["bot"]["piModel"])
        room = rpc("group", member_ids=[a["id"],b["id"]])["room"]
        scope = dict(room_id=room["id"],room_revision=room["revision"])
        receipt = rpc("message",**scope,text="@B hello",request_id="a")
        self.assertNotIn("dispatch",rpc("message",**scope,text="@B hello",request_id="a"))
        task, = receipt["dispatch"]
        self.assertEqual(task["targetID"],b["id"])
        identity = dict(**scope,task_id=task["id"],member_id=b["id"],execution_generation=1)
        rpc("room_result",**identity,status="deferred")
        rpc("room_retry",**identity)
        with self.assertRaises(ValueError):
            rpc("room_result",**identity,status="settled",text="stale")
        rpc("stop",**scope)
        identity["execution_generation"] = 2
        rpc("room_result",**identity,status="settled",text="late")
        view = rpc("room_snapshot",**scope,after_seq=1)
        self.assertFalse(view["roomState"]["driver_status"]["working"])
        self.assertEqual([e["kind"] for e in view["roomLog"]["events"]],["turn.deferred","turn.cancelled"])
        self.assertEqual(rpc("list")["tasks"][0]["status"],"cancelled")
        with self.assertRaises(ValueError):
            rpc("message",room_id=room["id"],room_revision="stale",text="no",request_id="b")


if __name__ == '__main__':
    unittest.main()
