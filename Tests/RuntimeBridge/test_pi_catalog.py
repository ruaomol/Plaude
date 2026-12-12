"""Hermetic checks for the Pi catalogue, permission transactions and call settings."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'Resources/RuntimeBridge'))
import pi_bridge
import pi_catalog
import pi_skills


class PiCatalogTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.agent = self.home / "agent"
        override = patch.dict(os.environ, PI_CODING_AGENT_DIR=str(self.agent), XDG_STATE_HOME=str(self.home / "state"))
        override.start()
        self.addCleanup(override.stop)

    def call(self, action, operation="customizations", **fields):
        return pi_bridge.command(dict(operation=operation, action=action, **fields))

    def test_start_offline_without_empty_shelves(self):
        with patch.object(pi_catalog, "fetch", side_effect=AssertionError):
            for op, action in [("skills_market","catalog"), ("customizations","connectors"), ("customizations","plugins")]:
                result = self.call(action, op, discover=True, cachedOnly=True)
                self.assertGreater(len(result["items"]), 1)
                self.assertTrue(result["refreshNeeded"])
                if op=="customizations":
                    self.assertTrue(result["discovery"]["banners"])
        self.assertFalse(self.agent.exists())

    def test_gallery_page_and_query_have_separate_cache(self):
        data = b'<span class="packages-count">51-51 / 51</span><article data-package-card="true" data-package-name="pi-local" data-package-types="extension"><p class="packages-desc">Local</p></article>'
        with patch.object(pi_catalog, "fetch", return_value=data) as fetch:
            response = self.call("plugins", discover=True, query="local", page=2)
            self.assertEqual(response["pages"],2)
            self.assertIn("name=local&page=2", fetch.call_args.args[0])
        cached = self.call("plugins", discover=True, query="local", page=2, cachedOnly=True)
        self.assertEqual(cached["items"][0]["description"],"Local")
        self.assertFalse(cached["refreshNeeded"])
        self.assertFalse(self.call("plugins", discover=True, query="else", page=2, cachedOnly=True)["items"])

    def test_npm_fallback_filters_and_deduplicates(self):
        def hit(name, tags):
            return {"package": {"name":name, "description":"Extension", "keywords":tags}}
        row = hit("unit-tool",["pi-package"])
        data = json.dumps({"objects":[hit("unit-one",[]), hit("other",["pi-package"]), row, row],"total":4}).encode()
        with patch.object(pi_catalog,"fetch",side_effect=[ValueError(),data]):
            result=self.call("plugins",discover=True,query="unit")
        self.assertTrue(result["partial"])
        self.assertEqual([i["id"] for i in result["items"]],["npm:unit-tool"])

    def test_registry_cursor_and_public_fields(self):
        data = {"servers":[{"server":{"name":"com.example/tool","remotes":[
            {"type":"sse","url":"https://example.invalid/events"},
            {"type":"streamable-http","url":"https://example.invalid/tool"}]}}],
            "metadata":{"nextCursor":"one/two"}}
        with patch.object(pi_catalog,"fetch",return_value=json.dumps(data).encode()) as fetch:
            first=self.call("connectors",discover=True,query="example")
            self.assertEqual(first["total"],1)
            self.call("connectors",discover=True,query="example",page=2)
            self.assertIn("cursor=one%2Ftwo",fetch.call_args.args[0])
        pi_catalog.save(self.agent/"mcp.json",dict(mcpServers={"demo":{"url":"https://example.invalid/private","headers":{"Test":"sensitive"}}}))
        self.assertNotIn("private",json.dumps(self.call("connectors")))
        self.assertNotIn("sensitive",json.dumps(self.call("details",kind="connector",name="mcp:demo")))

    def test_approved_once_revision_checked(self):
        path=self.agent/"mcp.json"
        pi_catalog.save(path,{"mcpServers":{"demo":{"url":"https://example.invalid/mcp"}}})
        def prepare():
            t=self.call("prepare",intent="toggle",kind="connector",name="mcp:demo",enabled=False)["transaction"]
            return {"transactionID":t["id"],"revision":t["revision"],"approved":True}
        action=prepare()
        self.assertTrue(self.call("connectors")["items"][0]["enabled"])
        with self.assertRaises(ValueError):
            self.call("apply",profile="other",**action)
        self.assertFalse(self.call("apply",**action)["entry"]["enabled"])
        with self.assertRaises(ValueError):
            self.call("apply",**action)
        action=prepare()
        pi_catalog.save(path,{"mcpServers":{}})
        with self.assertRaises(ValueError):
            self.call("apply",**action)

    def test_call_settings_do_not_overwrite_newer_choice(self):
        config=self.call("get","companion")
        request=dict(patch={"callModel":"provider:vision"},revision=config["revision"])
        self.call("save","companion",**request)
        with self.assertRaises(ValueError):
            self.call("save","companion",**request)
        self.assertEqual(self.call("get","companion")["callModel"],"provider:vision")
        self.assertEqual(self.call("get","companion",profile="other")["callModel"],"")

    def test_skill_ownership_lifecycle(self):
        def task(action):
            return self.call(action,"skills_market",identifier="npm:fixture")
        with patch.object(pi_skills,"read_bundle",return_value=("2.0",{"demo":{"SKILL.md":b"hello","notes/text":b"example"}})):
            row=task("install")["installed"][0]
            file=self.agent/"skills"/row["install_path"]/"SKILL.md"
            self.assertTrue(task("trial_ready")["ready"])
            self.assertEqual(file.read_bytes(),b"hello")
            task("update")
            file.write_bytes(b"edited")
            with self.assertRaises(ValueError):
                task("uninstall")
            self.assertEqual(file.read_bytes(),b"edited")
            file.write_bytes(b"hello")
            self.assertEqual(task("uninstall")["installed"],[])
            self.assertFalse(file.exists())

    def test_archive_integrity_and_containment(self):
        stream=io.BytesIO()
        with tarfile.open(mode="w:gz",fileobj=stream) as archive:
            archive.addfile(tarfile.TarInfo("package/skills/../other/SKILL.md"))
        raw=stream.getvalue()
        for checksum in ["wrong",base64.b64encode(hashlib.sha512(raw).digest()).decode()]:
            manifest=dict(name="fixture",keywords=["pi-package"],dist={"integrity":"sha512-"+checksum,"tarball":"https://registry.npmjs.org/fixture"})
            with patch.object(pi_skills,"fetch",side_effect=[json.dumps(manifest).encode(),raw]), self.assertRaises(ValueError):
                self.call("install","skills_market",identifier="npm:fixture")
        self.assertFalse(self.agent.exists())


if __name__=='__main__':
    unittest.main()
