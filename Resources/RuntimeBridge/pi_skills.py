"""Import the skill directories in a Pi npm package, without running npm or its hooks."""
from __future__ import annotations

import base64
import fcntl
import fnmatch
import gzip
import hashlib
import io
import json
import os
import re
import shutil
import tarfile
import tempfile
from pathlib import Path
from urllib.parse import quote

from pi_catalog import NPM, digest, fetch, read, save, skill_card


def read_bundle(identifier):
    name = identifier.removeprefix("npm:")
    if len(name)>214 or not NPM.fullmatch(name):
        raise ValueError("请输入有效的 Pi npm 包名。")
    meta = json.loads(fetch("https://registry.npmjs.org/" + quote(name, safe="@") + "/latest"))
    if meta.get("name") != name or "pi-package" not in meta.get("keywords", []):
        raise ValueError("不是 Pi 市场包。")
    archive = fetch(meta["dist"]["tarball"], 20_000_000)
    actual = base64.b64encode(hashlib.sha512(archive).digest()).decode()
    if meta["dist"].get("integrity") != "sha512-" + actual:
        raise ValueError("包内容校验失败。")
    with gzip.GzipFile(fileobj=io.BytesIO(archive)) as stream:
        raw = stream.read(48_000_001)
    if len(raw)>48_000_000:
        raise ValueError("技能包过大。")
    files = {}
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as bundle:
        for index, member in enumerate(bundle):
            if index>4000:
                raise ValueError("技能包文件数量过多。")
            if not member.isfile() or not member.name.startswith("package/"):
                continue
            path = member.name[8:]
            if "\\" in path or not path.isprintable() or any(p in ("", ".", "..") for p in path.split("/")):
                raise ValueError("技能包中的路径无效。")
            if member.size > 8_000_000 or member.sparse is not None:
                raise ValueError("技能包文件过大。")
            files[path] = bundle.extractfile(member).read()
    manifest = json.loads(files["package.json"])
    if manifest.get("name")!=name or manifest.get("version")!=meta.get("version"):
        raise ValueError("技能包版本不符。")
    patterns = manifest.get("pi",{}).get("skills",["skills","SKILL.md"])
    def matches(path, pattern):
        pat = pattern.removeprefix("./").rstrip("/")
        return pat in ("", ".") or fnmatch.fnmatchcase(path,pat) or fnmatch.fnmatchcase(path,pat+"/SKILL.md") or path.startswith(pat+"/")
    skills = {}
    for path, content in sorted(files.items()):
        if path.split("/")[-1]!="SKILL.md" or not any(matches(path,p) for p in patterns if not p.startswith("!")):
            continue
        if any(matches(path,p[1:]) for p in patterns if p.startswith("!")):
            continue
        prefix = path[:-8]
        source = content.decode("utf-8-sig")
        header = source.split("\n---",1)[0] if source.startswith("---") else ""
        field = re.search(r"(?m)^name:\s*['\"]?([a-zA-Z0-9_.-]+)['\"]?\s*$",header)
        skill = field[1] if field else (prefix.rstrip("/").split("/")[-1] or name.split("/")[-1])
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,99}",skill) or skill.casefold() in {s.casefold() for s in skills}:
            raise ValueError("技能名称无效或重复。")
        # Include the skill's references and scripts as inert files. No
        # extraction of symlinks, executable modes, or package-level hooks.
        skills[skill] = {p[len(prefix):]:b for p,b in files.items() if p.startswith(prefix) and
                         not any(part.startswith(".") or part=="node_modules" for part in p[len(prefix):].split("/"))}
    if not skills:
        raise ValueError("没有找到可独立安装的 SKILL.md，请检查此包的 Pi 扩展。")
    return meta["version"], skills


class SkillShelf:
    def __init__(self, catalog):
        self.catalog = catalog
        self.root = catalog.agent/"skills"
        self.owners = catalog.cache/"owned-skills.json"

    def folder(self, identifier):
        return self.root/("plaude-"+digest(identifier)[:24])

    def installed(self):
        rows=[]
        for ident, row in read(self.owners,{}).items():
            folder=self.folder(ident)
            for name in row["names"]:
                path=folder/name/"SKILL.md"
                if path.is_file() and path.resolve().is_relative_to(folder.resolve()) and not folder.is_symlink():
                    rows.append(dict(identifier=ident,name=name,install_path=folder.name+"/"+name,version=row["version"]))
        return rows

    def preview(self, identifier):
        version, skills = read_bundle(identifier)
        name = next(iter(skills))
        files = dict(skills[name])
        for other, more in list(skills.items())[1:]:
            files.update({other+"/"+p:b for p,b in more.items()})
        path = self.catalog.request.get("file","SKILL.md")
        if path not in files:
            raise ValueError("此文件已变化，请重新打开。")
        data = files[path]
        binary = len(data)>500_000 or b"\0" in data
        entry = skill_card(self.catalog.lookup(identifier,"skill"))
        if len(skills)>1:
            entry["description"] += "\n包含 " + "、".join(skills.keys())
        return dict(entry, version=version, contentAvailable=not binary, files=sorted(files), bundleAvailable=True,
                    content="" if binary else data.decode(errors="replace"),binary=binary,
                    notice="此文件过大或为二进制文件。" if binary else "")

    @staticmethod
    def fingerprint(folder):
        hashes = {}
        for path in folder.rglob("*"):
            if path.is_symlink() or not (path.is_dir() or path.is_file()):
                raise ValueError("本地技能已修改，请检查目录。")
            if path.is_file():
                hashes[str(path.relative_to(folder))]=hashlib.sha256(path.read_bytes()).hexdigest()
        return digest(hashes)

    def mutate(self, action, identifier):
        contents = read_bundle(identifier) if action!="uninstall" else None
        with (self.catalog.cache/"write.lock").open("a") as lock:
            fcntl.flock(lock,fcntl.LOCK_EX)
            owners = read(self.owners,{})
            target = self.folder(identifier)
            self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
            if self.root.is_symlink() or target.is_symlink():
                raise ValueError("技能库路径无效。")
            previous = owners.get(identifier)
            if action=="install" and (previous or target.exists()):
                raise ValueError("技能已安装，请刷新。")
            if action!="install" and (not previous or not target.is_dir() or self.fingerprint(target)!=previous["fingerprint"]):
                raise ValueError("技能已在本地修改或移动，已保留原文件。")
            with tempfile.TemporaryDirectory(dir=self.root,prefix=".install-") as tmp:
                work = Path(tmp)/"new"
                backup = Path(tmp)/"previous"
                if contents:
                    version, skills = contents
                    for path in self.root.rglob("SKILL.md"):
                        if path.is_relative_to(target) or not path.is_file() or not path.resolve().is_relative_to(self.root.resolve()):
                            continue
                        with path.open("rb") as stream:
                            header = stream.read(4096).decode(errors="replace").split("\n---",1)[0]
                        m = re.search(r"(?m)^name:\s*['\"]?([\w.-]+)",header)
                        if (m[1] if m else path.parent.name) in skills:
                            raise ValueError("同名技能已存在，已保留原文件。")
                    for name, files in skills.items():
                        for path, data in files.items():
                            dest = work/name/path
                            dest.parent.mkdir(parents=True,exist_ok=True)
                            with dest.open("xb") as f:
                                f.write(data)
                    owners[identifier] = dict(version=version,names=list(skills),fingerprint=self.fingerprint(work))
                else:
                    del owners[identifier]
                if previous:
                    target.rename(backup)
                try:
                    if contents:
                        work.rename(target)
                    save(self.owners,owners)
                except BaseException:
                    if contents and not work.exists():
                        target.rename(work)
                    if previous:
                        backup.rename(target)
                    raise

    def dispatch(self, action):
        r = self.catalog.request
        if action=="catalog":
            page = self.catalog.browse("skill")
            return dict(page,items=[skill_card(row) for row in page["items"]],installed=self.installed())
        if action in ("list","installed"):
            return dict(installed=self.installed())
        identifier = r.get("identifier","").strip()
        if identifier:
            identifier = "npm:"+identifier.removeprefix("npm:")
        elif r.get("name"):
            identifier = next((item["identifier"] for item in self.installed() if item["name"]==r["name"]), "")
            if not identifier:
                raise ValueError("未找到已安装的技能。")
        if action=="preview":
            return self.preview(identifier)
        if action=="trial_ready":
            item=next((item for item in self.installed() if item["identifier"]==identifier),None)
            return dict(ready=bool(item),installed=bool(item),name=item["name"] if item else "")
        if action=="update" and not identifier:
            for key in read(self.owners,{}):
                self.mutate(action,key)
        elif action in ("update","uninstall","install") and identifier:
            self.mutate(action,identifier)
        else:
            raise ValueError("无效的技能操作。")
        return dict(success=True,identifier=identifier,installed=self.installed(),log="已更新技能库。")
