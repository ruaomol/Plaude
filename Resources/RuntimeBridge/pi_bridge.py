"""Small Plaude-owned control plane used beside Pi RPC.

Pi owns inference and tool execution. This file stores only presentation
state, workspace checkpoints and discovery metadata that the native UI needs.
"""
from __future__ import annotations
import hashlib, json, os, shutil, time, uuid, datetime
from pathlib import Path
from stat import S_ISREG
import fcntl

# The Pi bridge owns the Bot record format while the shipped Clawd pack owns
# the actual artwork. Keep the native and bridge-side appearance vocabulary in
# one small, inspectable contract so old profile data cannot select missing art.
AVATAR_SHAPES = ('none', 'band', 'beanie', 'bow', 'cat', 'crown', 'fedora', 'flower', 'halo', 'hard', 'headphones', 'party', 'top', 'wizard')
AVATAR_COLORS = ('ink', 'clay', 'coral', 'sand', 'sage', 'slate', 'rose', 'black', 'brown', 'red', 'orange', 'yellow', 'green', 'cyan', 'blue', 'violet', 'magenta', 'gray')

def canonical_avatar_shape(value: str) -> str:
    return value if value in AVATAR_SHAPES else 'none'

def canonical_avatar_color(value: str) -> str:
    return value if value in AVATAR_COLORS else 'clay'

def root() -> Path:
    path = Path(os.environ.get("XDG_STATE_HOME", str(Path.home()/"Library/Application Support/Plaude/Runtime/state"))) / "plaude-desktop"
    path.mkdir(parents=True, exist_ok=True)
    return path

def key(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()

def state_path(session: str) -> Path: return root() / (key(session) + ".json")

def load_state(session: str, create=False):
    path = state_path(session)
    if path.exists(): return json.loads(path.read_text())
    if create:
        value = {"sessionID": session, "mode": "execute", "turns": [], "selectedSkills": []}
        path.write_text(json.dumps(value, ensure_ascii=False)); return value
    return None

def save_state(session: str, value): state_path(session).write_text(json.dumps(value, ensure_ascii=False))

def bot_file() -> Path: return root() / "bots.json"

def load_bots():
    try:
        value = json.loads(bot_file().read_text())
        value.setdefault("bots", []); value.setdefault("rooms", [])
        migrated = False
        for row in value["bots"]:
            # A legacy row may still be present if a user copied an old state
            # file into the new Plaude runtime. Rebuild its execution identity
            # instead of allowing the old session or backend to reopen.
            if row.get("aiTool") not in (None, "", "pi") or not row.get("sessionID"):
                row["aiTool"] = "pi"
                row["model"] = row.get("piModel") or row.get("model") or ""
                row["piModel"] = row["model"]
                row["sessionID"] = "pi-bot-session-" + uuid.uuid4().hex
                row["revision"] = "1"
                row["sessionFile"] = pi_session_file(row["sessionID"], row.get("workspace") or str(Path.cwd()))
                row["readError"] = ""
                row["creating"] = False
                row["cleanupFence"] = ""
                migrated = True
        if migrated: save_bots(value)
        return value
    except FileNotFoundError:
        return {"bots": [], "rooms": []}

def save_bots(value):
    write_json(bot_file(), value)

def pi_session_file(session: str, cwd: str) -> str:
    directory = session_directory()
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace(":", "-").replace(".", "-")
    path = directory / f"{stamp}_{session}.jsonl"
    header = {"type": "session", "version": 3, "id": session, "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(), "cwd": cwd}
    path.write_text(json.dumps(header, ensure_ascii=False) + "\n")
    return str(path)

def bot_row(fields, previous=None):
    now = time.time()
    row = dict(previous or {})
    row.setdefault("id", "bot-" + uuid.uuid4().hex[:12])
    row.setdefault("sessionID", "bot-session-" + uuid.uuid4().hex)
    row.setdefault("revision", "1")
    row.setdefault("createdAt", now)
    row.setdefault("workspace", fields.get("workspace") or str(Path.cwd()))
    row.setdefault("name", fields.get("name") or "Pi 同事")
    row.setdefault("role", fields.get("role") or "协作助手")
    row.setdefault("instructions", fields.get("instructions") or "")
    row["avatarShape"] = canonical_avatar_shape(fields.get("avatar_shape") or row.get("avatarShape") or "none")
    row["avatarColor"] = canonical_avatar_color(fields.get("avatar_color") or row.get("avatarColor") or "clay")
    row["aiTool"] = "pi"
    row.setdefault("model", fields.get("model") or "")
    row["piModel"] = fields.get("piModel") or fields.get("model") or row.get("piModel") or row.get("model") or ""
    row.setdefault("effort", fields.get("effort") or "medium")
    row.setdefault("approvalPolicy", fields.get("approval_policy") or "on-request")
    row.setdefault("archived", False); row.setdefault("pinned", False)
    row.setdefault("readError", ""); row.setdefault("creating", False); row.setdefault("cleanupFence", "")
    return row

def room_log(room, after=0):
    events = room.get("events", [])
    return {"events": events[after:], "cursor": len(events)}


def room_state(room):
    tasks = room.get("tasks", [])
    pending = [{"kind": "retry", "task_id": task["id"], "member_id": task["targetID"],
                "execution_generation": task["executionGeneration"]}
               for task in tasks if task["status"] == "deferred"]
    return {"driver_status": {"working": any(t["status"] == "running" for t in tasks), "pending_actions": pending}}


def public_room(room):
    return {k: room[k] for k in ("id", "name", "revision", "memberIDs", "leadID", "sessions") if k in room}


def room_event(room, kind, payload):
    events = room.setdefault("events", [])
    event = dict(event_id=uuid.uuid4().hex, seq=len(events)+1, kind=kind, payload=payload,
                 room_id=room["id"], created_at=time.time())
    events.append(event)
    return event


def finish_delivery(room, task, status, text):
    if task["status"] != "running":
        return
    payload = dict(task_id=task["id"], member_id=task["targetID"], execution_generation=task["executionGeneration"])
    if status == "settled" and text.strip():
        room_event(room, "message.member", dict(payload, text=text))
    elif status == "cancelled":
        room_event(room, "turn.cancelled", dict(payload, reason="已停止"))
    else:
        status = "deferred"
        room_event(room, "turn.deferred", dict(payload, error="暂时没能完成回复，请重试。"))
    task.update(status=status, updatedAt=time.time())


def room_operation(value, action, request):
    room = next((r for r in value["rooms"] if r["id"] == request.get("room_id")), None)
    if not room:
        raise ValueError("群聊不存在。")
    tasks = room.setdefault("tasks", [])
    if action == "room_snapshot":
        return dict(roomID=room["id"], roomRevision=room["revision"], room=public_room(room),
                    roomLog=room_log(room, max(0, int(request.get("after_seq", 0)))),
                    roomState=room_state(room), tasks=tasks)
    if action == "attachment":
        event = next((e for e in room.get("events", []) if e["event_id"] == request["event_id"]), None)
        if event and any(a["attachment_id"] == request["attachment_id"] for a in event["payload"].get("attachments", [])):
            return room["files"][request["attachment_id"]]
        raise ValueError("找不到群聊附件。")
    if request.get("room_revision") != room["revision"]:
        raise ValueError("群聊已变化，请重新打开。")
    if action == "stop":
        voice_request = request.get("voice_request_id")
        source = None
        if voice_request is not None:
            source = next((e["seq"] for e in room.get("events", []) if e["kind"] == "message.user"
                           and e["payload"].get("client_event_id") == voice_request), None)
            if source is None:
                return {"stopped": []}
        stopped = [t for t in tasks if t["status"] == "running" and (source is None or t["inputSeq"] == source)]
        for task in stopped:
            finish_delivery(room, task, "cancelled", "")
        save_bots(value)
        return {"stopped": [t["id"] for t in stopped]}
    if action in ("room_retry", "room_result"):
        task = next((t for t in tasks if t["id"] == request["task_id"] and t["targetID"] == request["member_id"]
                     and t["executionGeneration"] == request["execution_generation"]), None)
        if not task:
            raise ValueError("群聊任务已变化。")
        if action == "room_result":
            finish_delivery(room, task, request["status"], request.get("text", ""))
            save_bots(value)
            return {"status": task["status"]}
        if task["status"] != "deferred":
            raise ValueError("该任务已处理。")
        task.update(status="running", executionGeneration=task["executionGeneration"]+1, updatedAt=time.time(), owner=os.getppid())
        save_bots(value)
        return {"retried": True, "dispatch": [task]}
    if action == "room_input":
        task = next((t for t in tasks if t["id"] == request["task_id"] and t["status"] == "running"
                     and t["executionGeneration"] == request["execution_generation"] and t["targetID"] == request["member_id"]), None)
        if not task:
            raise ValueError("群聊任务已结束。")
        prior = room["events"][:task["inputSeq"]]
        names = {b["id"]:b["name"] for b in value["bots"]}
        history = [{"speaker": names.get(e["payload"].get("member_id"), "用户"), "text": e["payload"]["text"]}
                   for e in prior[-25:-1] if e["kind"].startswith("message.")]
        event = prior[-1]
        return {"text":event["payload"]["text"], "history": json.dumps(history,ensure_ascii=False)[-10000:],
                "event_id":event["event_id"], "attachments":event["payload"].get("attachments", [])}
    receipt_id = request.get("request_id")
    text = request.get("text", "")
    blocks = request.get("blocks") or []
    if not receipt_id or not (text.strip() or blocks):
        raise ValueError("缺少群聊消息。")
    receipt = dict(accepted=True, client_event_id=receipt_id)
    previous = next((e for e in room.get("events", []) if e["payload"].get("client_event_id") == receipt_id), None)
    digest = key(json.dumps(blocks, sort_keys=True, separators=(",", ":"), ensure_ascii=False)) if blocks else None
    if previous:
        if previous["payload"]["text"] != text or previous["payload"].get("attachment_digest") != digest:
            raise ValueError("消息内容已变化。")
        return receipt
    members = [b for b in value["bots"] if b["id"] in room["memberIDs"] and not b.get("archived")]
    if not members:
        raise ValueError("没有可用的群聊成员。")
    # Honor explicit recipients. Ordinary messages go to the room lead.
    import re
    targets = [b for b in members if re.search(r"@" + re.escape(b["name"]) + r"(?=$|[\s,，。:：、])", text)]
    if len({b["name"] for b in targets}) != len(targets):
        raise ValueError("群内有同名成员，请先修改同事名字。")
    if not targets:
        targets = [next((b for b in members if b["id"] == room.get("leadID")), members[0])]
    attachments = []
    for block in blocks:
        import base64
        if block["type"] == "image":
            data = base64.b64decode(block["data"], validate=True)
            name = "image." + {"image/jpeg":"jpg", "image/webp":"webp"}.get(block.get("mimeType"),"png")
            descriptor = dict(type="image", mimeType=block.get("mimeType") or "image/png")
        elif block["type"] == "resource":
            data = block["resource"].get("text","").encode()
            name = Path(block["resource"].get("uri","")).name or "attachment.txt"
            descriptor = dict(type="resource", uri=block["resource"].get("uri",""))
        else:
            raise ValueError("群聊只支持内嵌图片和文本附件。")
        if not data or len(data) > 5 * 1024 * 1024:
            raise ValueError("群聊附件为空或超出 5 MB。")
        info = dict(name=name, attachment_id=uuid.uuid4().hex, size=len(data))
        room.setdefault("files", {})[info["attachment_id"]] = dict(info, **descriptor, data_base64=base64.b64encode(data).decode())
        attachments.append(info)
    event = room_event(room, "message.user", dict(text=text, client_event_id=receipt_id, attachments=attachments, attachment_digest=digest))
    dispatch = [dict(id=uuid.uuid4().hex, roomID=room["id"], targetID=bot["id"], status="running", updatedAt=time.time(),
                     inputSeq=event["seq"], executionGeneration=1, owner=os.getppid()) for bot in targets]
    tasks.extend(dispatch)
    save_bots(value)
    return dict(receipt, dispatch=dispatch)


def bot_response(value):
    bots = value.get("bots", [])
    rooms = value.get("rooms", [])
    return {"bots": bots, "rooms": [public_room(r) for r in rooms], "tasks": [t for r in rooms for t in r.get("tasks", [])],
            "activity": value.get("activity", []), "links": value.get("links", []),
            "roomLogs": {r["id"]:room_log(r) for r in rooms}, "roomStates": {r["id"]:room_state(r) for r in rooms},
            "retiredSessionIDs": value.get("retiredSessionIDs", []), "coordinatorID": bots[0]["id"] if bots else ""}

def bot_operation(request):
    value = load_bots(); action = request.get("action", "list")
    bots = value["bots"]
    if action in {"room_input","room_snapshot","room_retry","room_result","message","attachment"} or action == "stop" and request.get("room_id"):
        return room_operation(value, action, request)
    if action in {"list", "bootstrap"}:
        # A previous desktop process may have quit before writing its receipt.
        interrupted = False
        for room in value["rooms"]:
            for task in room.get("tasks", []):
                if task["status"] == "running" and task.get("owner", 0) > 0 and task["owner"] != os.getppid():
                    try: os.kill(task["owner"], 0)
                    except ProcessLookupError:
                        finish_delivery(room, task, "deferred", "")
                        interrupted = True
                    except PermissionError: pass
        if interrupted: save_bots(value)
        if action == "bootstrap" and not bots:
            row = bot_row({"name": "Pi", "role": "协作助手", "workspace": str(Path.cwd())})
            row["sessionFile"] = pi_session_file(row["sessionID"], row["workspace"]); bots.append(row); save_bots(value)
        response = bot_response(value)
        if action == "bootstrap" and bots: response["coordinatorID"] = bots[0]["id"]
        return response
    if action == "create":
        row = bot_row(request); row["sessionFile"] = pi_session_file(row["sessionID"], row["workspace"]); bots.append(row); save_bots(value)
        return {"bot": row, "verified": True}
    target = next((row for row in bots if row["id"] == request.get("bot_id")), None)
    if action in {"update", "appearance", "memory"} and target:
        if action == "memory":
            memory = value.setdefault("memory", {}).setdefault(target["id"], {"revision": "1", "text": ""})
            if "text" not in request and "memory" not in request:
                return {"memory": memory}
            if request.get("revision") != memory["revision"]:
                raise ValueError("同事记忆已变化，请重新载入。")
            memory["text"] = request.get("text", request.get("memory"))
            memory["revision"] = str(int(memory.get("revision", "0")) + 1); save_bots(value)
            return {"memory": memory}
        if request.get("revision",target["revision"]) != target["revision"]:
            raise ValueError("同事资料已变化，请重新载入。")
        if "pi_model" in request:
            target["piModel"] = request["pi_model"]
        elif "model" in request and request["model"] != target.get("model"):
            target["piModel"] = request["model"]
        for key in ("name", "role", "instructions", "avatar_shape", "avatar_color", "archived", "pinned", "piModel", "model", "effort", "approval_policy"):
            if key in request:
                output_key = {"avatar_shape":"avatarShape", "avatar_color":"avatarColor", "approval_policy":"approvalPolicy"}.get(key, key)
                field = request[key]
                if key == "avatar_shape": field = canonical_avatar_shape(field)
                if key == "avatar_color": field = canonical_avatar_color(field)
                target[output_key] = field
        target["revision"] = str(int(target.get("revision", "0")) + 1); save_bots(value)
        return {"bot": target, "verified": True}
    if action in {"delete", "clear"}:
        previous = request.get("sessionID")
        if previous and previous in value.get("retiredSessionIDs", []):
            return {"cleanup": {"verified": True}}
        if not target or target["revision"] != request.get("revision") or target["sessionID"] != previous:
            raise ValueError("同事或对话已变化，请刷新后重试。")
        paths = session_files().get(previous, [])
        if paths and str(paths[0][0]) != target.get("sessionFile"):
            raise ValueError("同事的会话文件与记录不符。")
        if any(t["status"] == "running" for r in value["rooms"] if target["id"] in r["memberIDs"] for t in r.get("tasks", [])):
            raise ValueError("请先停止正在执行的群聊任务。")
        update_library_entry("delete", previous, paths, {})
        if previous in session_files():
            raise ValueError("同事的历史记录仍存在，请重试。")
        value.setdefault("retiredSessionIDs", []).append(previous)
        value.get("memory", {}).pop(target["id"], None)
        if action == "delete":
            value["bots"] = [row for row in bots if row["id"] != target["id"]]
            for room in value["rooms"]:
                if target["id"] in room.get("memberIDs", []):
                    room["memberIDs"].remove(target["id"])
                    if room.get("leadID") == target["id"]:
                        room["leadID"] = next(iter(room["memberIDs"]), "")
                    room["revision"] = str(int(room["revision"]) + 1)
            value["rooms"] = [room for room in value["rooms"] if room.get("memberIDs")]
        else:
            target["sessionID"] = "pi-bot-session-" + uuid.uuid4().hex
            target["sessionFile"] = pi_session_file(target["sessionID"], target["workspace"])
            target["cleanupFence"] = ""
            target["revision"] = str(int(target.get("revision", "0")) + 1)
        save_bots(value)
        return {"cleanup": {"verified": True}, "bot": target}
    if action == "group":
        members = request.get("member_ids", [])
        if len(set(members)) != len(members) or len(members) < 2 or not set(members) <= {b["id"] for b in bots if not b.get("archived")}:
            raise ValueError("请选择至少两位不同的同事。")
        room = {"id": "room-" + uuid.uuid4().hex[:12], "name": request.get("name") or "Pi 群聊", "leadID": members[0] if members else "", "revision": "1", "memberIDs": members, "sessions": {}}
        value["rooms"].append(room); save_bots(value); return {"room": room, "verified": True}
    if action in {"room_rename", "room_disband"}:
        room = next((r for r in value["rooms"] if r["id"] == request.get("room_id")), None)
        if not room or request.get("room_revision") != room["revision"] or room_state(room)["driver_status"]["working"]:
            raise ValueError("群聊已变化或仍在工作，请稍后重试。")
        if action == "room_rename": room["name"] = request.get("name", room["name"]); room["revision"] = str(int(room.get("revision", "0")) + 1)
        if room and action == "room_disband": value["rooms"] = [r for r in value["rooms"] if r["id"] != room["id"]]
        save_bots(value); return {"verified": True, "room_id": request.get("room_id", "")}
    if action == "bot_model":
        if request.get("modelId") == "unknown:unknown":
            return {"modelId": ""}
        if not request.get("seedIfAbsent") or not value.get("chatModel"):
            value["chatModel"] = request.get("modelId", "")
            save_bots(value)
        return {"modelId": value["chatModel"]}
    if action == "bot_context":
        canonical, room_id = request.get("canonical"), request.get("roomID")
        bot = next((row for row in bots if row["sessionID"] == canonical), None) if canonical else None
        revision = request.get("revision")
        if room_id:
            room = next((row for row in value["rooms"] if row["id"] == room_id), None)
            if not room or room["revision"] != revision or request.get("botID") not in room["memberIDs"]:
                raise ValueError("群聊成员已变化。")
            bot = next((row for row in bots if row["id"] == request.get("botID")), None)
        elif revision and (not bot or bot["revision"] != revision):
            raise ValueError("同事资料已变化。")
        if not bot or bot.get("archived") or (request.get("botID") and request["botID"] != bot["id"]):
            raise ValueError("未找到同事。")
        return {"workspace": bot["workspace"], "name": bot["name"], "role": bot.get("role", ""),
                "instructions": bot.get("instructions", ""), "modelId": bot.get("piModel") or value.get("chatModel", ""),
                "memory": value.get("memory", {}).get(bot["id"], {}).get("text", "")}
    if action == "model_catalog": return {"availableModels": []}
    if action in {"operation_snapshot", "private_exchange", "artifacts", "rail_preview"}:
        return {"phase": "idle", "events": [], "items": []}
    raise ValueError("当前 Pi 不支持此同事操作。")

def companion(request):
    # Model choices belong to the Plaude profile, not Pi's global last model.
    action = request.get("action", "get")
    path = root() / ("companion-" + key(request.get("profile") or "default") + ".json")
    workspace = str(root().parents[2] / "Workspaces" / "Default")
    settings = dict(foregroundModel="", callModel="", backgroundModel="",
                    foregroundEffort="none", backgroundEffort="", access="workspace-write",
                    workspace=workspace, screenContext=False, observationFrame=True, retentionDays=0)
    if action == "history":
        return {"bundles": []}
    if action == "preview":
        return {"count": 0, "days": request.get("days", 0)}
    if action not in ("save","get"):
        raise ValueError("当前 Pi 版本不支持此历史操作。")
    with (root()/"companion.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        value = dict(settings, defaultWorkspace=workspace, revision="initial")
        if path.is_file():
            value.update(json.loads(path.read_text()))
        if action == "save":
            patch = request["patch"]
            if request.get("revision") != value["revision"]:
                raise ValueError("设置已更改，请刷新后再试。")
            for field, item in patch.items():
                if field not in settings or type(item) is not type(settings[field]):
                    raise ValueError("无效的通话设置。")
                if field.endswith("Model") and item and (":" not in item or len(item)>512 or not item.isprintable()):
                    raise ValueError("无效的 Pi 模型。")
                if field=="workspace" and (not Path(item).is_absolute() or not Path(item).is_dir()):
                    raise ValueError("请选择可用的文件夹。")
                if field=="access" and item not in ("read-only","workspace-write","full"):
                    raise ValueError("无效的操作权限。")
            value.update(patch, revision=uuid.uuid4().hex)
            write_json(path, value)
        return value


def session_directory():
    return Path(os.environ.get("PI_CODING_AGENT_SESSION_DIR", str(Path.home() / "Library/Application Support/Plaude/Runtime/sessions")))


def session_files():
    """Only a Pi header identifies a conversation. Never use a message ID or a filename substring."""
    directory = session_directory()
    if directory.is_symlink():
        raise ValueError("Pi 会话目录不能是符号链接。")
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    files = {}
    def failed(error):
        raise error
    for folder, _, names in os.walk(directory, onerror=failed, followlinks=False):
        for name in names:
            if not name.endswith(".jsonl"):
                continue
            path = Path(folder) / name
            try:
                stat = path.lstat()
                if not S_ISREG(stat.st_mode):
                    continue
                with path.open("rb") as stream:
                    header = json.loads(stream.readline(65536))
                if not isinstance(header, dict) or header.get("type") != "session":
                    continue
                sid = header.get("id") or header.get("sessionId")
                if isinstance(sid, str) and sid:
                    files.setdefault(sid, []).append((path, header, stat))
            except (ValueError, FileNotFoundError):
                continue
    return files


def library_entry(sid, entry, info, query):
    path, header, stat = entry
    count, preview, model, matches = 0, "", "", False
    title = header.get("name") or header.get("sessionName") or ""
    usage = dict(input_tokens=0, output_tokens=0, cache_read_tokens=0, cache_write_tokens=0)
    with path.open("rb") as stream:
        for line in stream:
            try:
                row = json.loads(line)
            except ValueError:
                continue  # A writer may still be finishing the last record.
            if not isinstance(row, dict):
                continue
            if row.get("type") == "session_info":
                title = row.get("name") or ""
            if row.get("type") != "message":
                continue
            msg = row.get("message")
            if not isinstance(msg, dict) or msg.get("role") not in ("user", "assistant"):
                continue
            count += 1
            if msg["role"] == "assistant":
                model = msg.get("model") or model
                tokens = msg.get("usage") or {}
                for field, key_name in zip(usage, ("input", "output", "cacheRead", "cacheWrite")):
                    if isinstance(tokens, dict) and isinstance(tokens.get(key_name), int):
                        usage[field] += tokens[key_name]
            if not query and (preview or msg["role"] != "user"):
                continue
            content = msg.get("content")
            text = content if isinstance(content, str) else " ".join(
                b["text"] for b in (content or []) if isinstance(b, dict)
                and b.get("type") == "text" and isinstance(b.get("text"), str))
            if msg["role"] == "user" and not preview:
                preview = " ".join(text[:256].split())[:65]
            if query and query in text.casefold():
                matches = True
    if not count:
        return None
    title = info.get("title") or title or preview or "未命名对话"
    if query and not matches and query not in title.casefold():
        return None
    try:
        started = datetime.datetime.fromisoformat(header["timestamp"].replace("Z", "+00:00")).timestamp()
    except (KeyError, AttributeError, TypeError, ValueError):
        started = stat.st_mtime
    return dict(id=sid, source="local", message_count=count, cwd=info.get("cwd") or header.get("cwd", ""),
                title=title[:200], title_source="manual" if info.get("title") else "pi",
                started_at=started, last_active=stat.st_mtime, model=model,
                pinned=bool(info.get("pinned")), archived=bool(info.get("archived")), **usage)


def write_json(path, value):
    tmp = path.with_name("." + uuid.uuid4().hex)
    try:
        with tmp.open("x", encoding="utf-8") as stream:
            json.dump(value, stream, ensure_ascii=False)
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def update_library_entry(action, sid, entries, request):
    info_path = root() / ("library-" + key(sid) + ".json")
    info = json.loads(info_path.read_text()) if info_path.exists() else {}
    if len(entries) > 1:
        raise ValueError("多个 Pi 文件使用相同的会话 ID，请先检查会话目录。")
    if action == "delete":
        state = state_path(sid)
        if entries:
            path, _, original = entries[0]
            current = path.lstat()
            if (not S_ISREG(current.st_mode) or not os.path.samestat(original, current)
                    or current.st_mtime_ns != original.st_mtime_ns or current.st_size != original.st_size):
                raise ValueError("对话已变化，请刷新后重试。")
            # A durable pending receipt lets a retry finish sidecar cleanup
            # after an interruption between unlink and acknowledgement.
            write_json(info_path, {**info, "deleting": True})
            path.unlink()
        elif not (info.get("deleting") or info.get("deleted") or state.exists()):
            raise ValueError("没有找到对应的 Pi 会话，请刷新后重试。")
        state.unlink(missing_ok=True)
        write_json(info_path, {"deleted": True})
        return {"id": sid, "success": True, "deletedIDs": [sid]}
    if not entries:
        raise ValueError("Pi 会话不存在。")
    if action in ("archive", "unarchive"):
        info["archived"] = action == "archive"
    elif action in ("pin", "unpin"):
        info["pinned"] = action == "pin"
    elif action == "rename":
        title = request.get("title", "").strip()
        if not 1 <= len(title) <= 200:
            raise ValueError("请输入 1–200 个字符的标题。")
        info["title"] = title
    elif action == "move":
        cwd = Path(request.get("cwd", ""))
        if not cwd.is_absolute() or not cwd.is_dir():
            raise ValueError("目标项目目录不存在。")
        info["cwd"] = str(cwd.resolve())
    else:
        raise ValueError("不支持此会话操作。")
    write_json(info_path, info)
    return {"id": sid, "success": True}


def session_library(request):
    action = request.get("action") or "list"
    if action == "installed":
        return {"installed": []}
    ids = request.get("ids", [])
    if action != "list" and (not isinstance(ids, list) or not 1 <= len(ids) <= 1000
                             or not all(isinstance(s, str) and 0 < len(s) <= 512 for s in ids)):
        raise ValueError("无效的 Pi 会话 ID。")
    with (root() / "library.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_SH if action in ("list", "exists", "locate") else fcntl.LOCK_EX)
        files = session_files()
        if action == "exists":
            return {"existingIDs": [sid for sid in ids if sid in files]}
        if action == "locate":
            entries = files.get(ids[0], [])
            if len(entries) > 1:
                raise ValueError("多个 Pi 文件使用相同的会话 ID。")
            return {"path": str(entries[0][0]) if entries else ""}
        roster = json.loads(bot_file().read_text()).get("bots", []) if bot_file().exists() else []
        reserved = {row.get("sessionID") for row in roster}
        if action != "list":
            results = []
            for sid in dict.fromkeys(ids):
                try:
                    if sid in reserved or sid.startswith(("bot-session-", "pi-bot-session-", "bot-voice-")):
                        raise ValueError("请在同事页面管理这段对话。")
                    results.append(update_library_entry(action, sid, files.get(sid, []), request))
                except (ValueError, OSError) as exc:
                    results.append({"id": sid, "success": False, "error": str(exc)})
            if action == "delete":
                remaining = session_files()
                for row in results:
                    if row["success"] and row["id"] in remaining:
                        row.update(success=False, deletedIDs=[], error="Pi 会话仍存在，请刷新后重试。")
            return {"results": results}
        scope, query = request.get("scope", "all"), request.get("query", "").strip().casefold()
        offset, rows = max(0, int(request.get("offset", 0))), []
        ordered = sorted(files, key=lambda sid: (-files[sid][0][2].st_mtime, sid))
        for sid in ordered:
            if sid in reserved or sid.startswith(("bot-session-", "pi-bot-session-", "bot-voice-")):
                continue
            info_path = root() / ("library-" + key(sid) + ".json")
            try:
                info = json.loads(info_path.read_text()) if info_path.exists() else {}
                if scope != "all" and bool(info.get("archived")) != (scope == "archived"):
                    continue
                row = library_entry(sid, files[sid][0], info, query)
            except FileNotFoundError:
                continue
            if row:
                rows.append(row)
                if len(rows) > offset + 100:
                    break
        return {"sessions": rows[offset:offset + 100], "nextOffset": offset + 100 if len(rows) > offset + 100 else None,
                "searchLimited": False}


def command(request):
    operation = request.get("operation", "")
    if operation in {"install", "model_configuration"}:
        return {"model": "", "provider": "pi"} if operation == "model_configuration" else {"installed": True, "modelConfiguration": {"model": "", "provider": "pi"}, "health": {"ready": True}}
    if operation == "session_library":
        return session_library(request)
    if operation in {"skills_market", "customizations"}:
        from pi_catalog import Catalog
        return Catalog(root(), request).dispatch()
    if operation == "companion":
        return companion(request)
    if operation == "tool_presentations": return {"items": [], "records": []}
    if operation in {"bots", "bot_model", "bot_context", "model_catalog"}:
        if operation != "bots" and "action" not in request: request = {**request, "action": operation}
        with (root() / "library.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            return bot_operation(request)
    if operation in {"work_sessions", "bot_schedule", "call_music", "call_tasks"}:
        return {"success": True, "items": [], "sessions": [], "bots": [], "rooms": [], "tasks": [], "events": [], "text": ""}
    session = request.get("sessionID", "")
    if not session:
        return {}
    with (root() / "library.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for sid in (session, request.get("childID")):
            if not sid:
                continue
            info_path = root() / ("library-" + key(sid) + ".json")
            if info_path.exists() and json.loads(info_path.read_text()).get("deleted"):
                if operation in {"end", "read"}:
                    return {}
                raise ValueError("这段 Pi 对话已删除。")
        return session_operation(request, session, operation)


def session_operation(request, session, operation):
    if operation == "begin":
        value = load_state(session, True); value["workspace"] = str(Path(request.get("workspace", Path.cwd())).resolve()); value["mode"] = request.get("mode", "execute"); value["backend"] = "pi"; save_state(session, value); return value
    if operation == "read": return load_state(session) or {}
    if operation == "end":
        value = load_state(session, True)
        for turn in value.get("turns", []): turn["active"] = False
        save_state(session, value); return value
    if operation == "mode":
        value = load_state(session, True); value["mode"] = request.get("mode", "execute"); save_state(session, value); return value
    if operation == "fork":
        child = request.get("childID", ""); value = load_state(session, True) or {}; save_state(child, {**value, "sessionID": child}); return load_state(child)
    return load_state(session) or {}

if __name__ == "__main__":
    try: print(json.dumps({"ok": True, "result": command(json.load(__import__("sys").stdin))}, ensure_ascii=False))
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False)); raise SystemExit(1)
