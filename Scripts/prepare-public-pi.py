#!/usr/bin/env python3
"""Prepare the pinned, unconfigured Pi CLI for a public macOS app."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import platform
import shutil
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / ".build/PublicPiDownload"
VERSION = "1.6.1"
UPSTREAM = "https://github.com/earendil-works/pi"
LICENSE_URL = f"https://raw.githubusercontent.com/earendil-works/pi/v{VERSION}/LICENSE"
LICENSE_SHA = "0457f5bcec3b3b211605dfb5d1a49042fd638f3686a410fe099c24a25af13c48"
TARGETS = {
    "arm64": ("arm64", "d8fd8e24c2a5054ae383d83b26f6eb6f950edf613917e434a52394f44cd4d933"),
    "x86_64": ("x64", "5c2df5744c7828cc8b78c5665a3a785cc073130005c711d35017c6a5c419169a"),
}

def verify(path, expected):
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != expected:
            raise ValueError(f"Checksum mismatch for {path.name}")

def cache_file(path, provided, url, digest):
    if path.exists() and provided is None:
        verify(path, digest)
        return
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        candidate = Path(tmp) / path.name
        if provided:
            shutil.copyfile(provided, candidate)
        else:
            subprocess.run(["/usr/bin/curl", "--fail", "--silent", "--show-error",
                            "--location", "--proto", "=https", "--proto-redir", "=https",
                            "--connect-timeout", "10", "--max-time", "180",
                            "--output", str(candidate), url], check=True)
        verify(candidate, digest)
        candidate.replace(path)

def stage(destination, archive, license_path, origin, digest, arch):
    executable = destination / "bin/pi"
    notice = {"version": VERSION, "architecture": arch, "archive": origin, "sha256": digest,
              "source": f"{UPSTREAM}/tree/v{VERSION}", "license": "MIT"}
    if destination.exists():
        # An existing source-tree build cache must not silently install stale bytes.
        if destination != ROOT / ".build/PublicPi":
            raise ValueError(f"Destination already exists: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        pack = Path(tmp) / "pack"
        (pack / "bin").mkdir(parents=True)
        seen = set()
        size = 0
        with tarfile.open(archive, "r:gz") as contents:
            for entry in contents:
                parts = PurePosixPath(entry.name).parts
                if not parts or parts[0] != "pi" or ".." in parts or "\\" in entry.name:
                    raise ValueError(f"Unsafe Pi archive entry: {entry.name}")
                if len(parts) == 1 and entry.isdir():
                    continue
                relative = parts[1:]
                if not relative or relative in seen or not (entry.isfile() or entry.isdir()):
                    raise ValueError(f"Invalid Pi archive entry: {entry.name}")
                seen.add(relative)
                if relative[0] in {"examples", "docs"}:
                    continue
                if relative[-1].lower() in {"auth.json", "models.json", "settings.json", ".env"}:
                    raise ValueError(f"Unexpected configuration in Pi archive: {entry.name}")
                target = pack.joinpath("bin", *relative)
                if entry.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                else:
                    size += entry.size
                    if size > 256 * 1024 * 1024:
                        raise ValueError("Pi archive exceeds uncompressed size limit")
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with contents.extractfile(entry) as source, target.open("xb") as out:
                        shutil.copyfileobj(source, out)
                    target.chmod(0o755 if entry.mode & 0o111 else 0o644)
        if not (pack / "bin/pi").is_file() or not ((pack / "bin/pi").stat().st_mode & 0o111):
            raise ValueError("Pi executable missing")
        shutil.copyfile(license_path, pack / "LICENSE")
        (pack / "SOURCE.json").write_text(json.dumps(notice, indent=2) + "\n", encoding="utf-8")
        if destination.exists():
            previous = Path(tmp) / "previous"
            destination.rename(previous)
            try:
                pack.rename(destination)
            except OSError:
                previous.rename(destination)
                raise
        else:
            pack.rename(destination)
    print(f"Prepared Pi {VERSION} ({arch}): {executable}")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--license", type=Path)
    parser.add_argument("--stage-to", type=Path)
    args = parser.parse_args()
    try:
        if platform.system() != "Darwin" or platform.machine() not in TARGETS:
            raise ValueError("A supported macOS build is required")
        if not (ROOT / "Resources/PublicEdition.json").is_file():
            raise ValueError("Bundled Pi is only prepared in the public checkout")
        arch, sha = TARGETS[platform.machine()]
        name = f"pi-darwin-{arch}.tar.gz"
        url = f"{UPSTREAM}/releases/download/v{VERSION}/{name}"
        archive, license_path = CACHE / name, CACHE / f"LICENSE-{VERSION}"
        if args.stage_to:
            if args.archive or args.license:
                raise ValueError("Staging only accepts the verified build cache")
            verify(archive, sha)
            verify(license_path, LICENSE_SHA)
        else:
            CACHE.mkdir(parents=True, exist_ok=True)
            cache_file(archive, args.archive, url, sha)
            cache_file(license_path, args.license, LICENSE_URL, LICENSE_SHA)
        stage(args.stage_to or ROOT / ".build/PublicPi", archive, license_path, url, sha, arch)
    except (ValueError, OSError, tarfile.TarError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"{exc}\n")

if __name__ == "__main__":
    main()
