#!/usr/bin/env python3
"""Import the user-supplied Live2D pack for a local Plaude build."""

import argparse
import base64
import fcntl
import hashlib
import io
import json
import re
import shutil
import tarfile
import tempfile
import urllib.request
from pathlib import Path, PurePosixPath


REPO = Path(__file__).resolve().parents[1]
LOCAL_PACK = REPO / "LocalAssets/CallStage"
ROLES = ("yukino", "yui", "iroha")
OUTFITS = ("shihuku", "seihuku")
PIXI_VERSION = "6.5.10"
PIXI_PACKAGES = {
    "pixi.js": (
        "Z2mjeoISml2iuVwT1e/BQwERYM2yKoiR08ZdGrg8y5JjeuVptfTrve4DbPMRN/kEDodesgQZGV/pFv0fE9Q2SA==",
        {
            "vendor/pixi.min.js": (
                "package/dist/browser/pixi.min.js",
                "403f2f2ee8145fa17f60c5c89403056efe2680e5096ec2762036486914ed19c5",
            ),
            "notices/PixiJS-MIT.txt": (
                "package/LICENSE",
                "536a16e090f0b6c1454a7c0b47ee8414a39a2f1724a154f10ca1edc750a2dcfd",
            ),
        },
    ),
    "@pixi/unsafe-eval": (
        "IC/SjQb4vXBgtcLeERjmgb55tdFVJizBQJLytaKFSlJk9gQf3itGmwx4yF/S3+ArrJpJdYrKSR9DB8XNw8oK/w==",
        {
            "vendor/pixi-unsafe-eval.min.js": (
                "package/dist/browser/unsafe-eval.min.js",
                "94bb4bfdbd015087772ee03bc4117e253c326e8ca73a61646bd331b22f6847ad",
            ),
            "notices/PixiJS-unsafe-eval-MIT.txt": (
                "package/LICENSE",
                "ef9ae15b5a2b39f6e1445fb1e12ade9f000ebb19c173fb1e505879ba215d9c9d",
            ),
        },
    ),
}
CORE = "vendor/live2dcubismcore.min.js"
CUBISM_PLUGIN = "vendor/pixi-live2d-display.cubism4.min.js"
CUBISM_PLUGIN_SHA256 = "af1267e6d52759b245766c578d905bfa025b532d5c3cc727c370957c4409e21b"
LOCAL_FILES = {
    CORE: "render/web/" + CORE,
    CUBISM_PLUGIN: "render/web/" + CUBISM_PLUGIN,
    "notices/Live2D-Cubism-Core-NOTICE.md": "LICENSES/Live2D-Cubism-Core-NOTICE.md",
    "notices/pixi-live2d-display-MIT.txt": "LICENSES/pixi-live2d-display-MIT.txt",
}
MODEL_FIELDS = {
    "Moc": ".moc3",
    "Physics": ".physics3.json",
    "Pose": ".pose3.json",
    "UserData": ".userdata3.json",
    "DisplayInfo": ".cdi3.json",
}


def checked_file(root, relative):
    source = (root / relative).resolve(strict=True)
    if not source.is_relative_to(root) or not source.is_file():
        raise ValueError(f"Invalid pack file {relative}")
    return source


def reference_path(value, suffix):
    if not isinstance(value, str) or not value.endswith(suffix):
        raise ValueError(f"Expected a {suffix} reference, got {value!r}")
    if any(part in ("", ".", "..") or not re.fullmatch(r"[A-Za-z0-9_.-]+", part)
           for part in value.split("/")):
        raise ValueError(f"Invalid model reference {value!r}")
    return PurePosixPath(value)


def model_files(root):
    files = set()
    for role in ROLES:
        for outfit in OUTFITS:
            relative = PurePosixPath(role, f"{role}_{outfit}.model3.json")
            try:
                model = json.loads(checked_file(root, relative).read_text(encoding="utf-8"))
                references = model["FileReferences"]
                if model["Version"] != 3 or references.keys() - MODEL_FIELDS.keys() - {
                    "Textures", "Expressions", "Motions"
                }:
                    raise ValueError("Unsupported Cubism model definition")
                if not references["Textures"]:
                    raise ValueError("No textures")
                assets = [reference_path(references["Moc"], ".moc3")]
                assets.extend(reference_path(path, ".png") for path in references["Textures"])
                assets.extend(reference_path(references[key], suffix)
                              for key, suffix in MODEL_FIELDS.items() if key != "Moc" and key in references)
                assets.extend(reference_path(entry["File"], ".exp3.json")
                              for entry in references.get("Expressions", []))
                for group in references.get("Motions", {}).values():
                    for motion in group:
                        if motion.get("Sound"):
                            raise ValueError("Motion sound assets are unsupported")
                        assets.append(reference_path(motion["File"], ".motion3.json"))
                role_root = (root / role).resolve(strict=True)
                if role_root.parent != root:
                    raise ValueError("Character directory is outside the model directory")
                for asset in assets:
                    checked_file(role_root, asset)
                    files.add(PurePosixPath(role, asset))
                files.add(relative)
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
                raise ValueError(f"{relative}: {error}") from error
    return sorted(files)


def copy_file(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def install_pixi(package, archive_digest, files, destination):
    if all((LOCAL_PACK / path).is_file() and sha256(LOCAL_PACK / path) == digest
           for path, (_, digest) in files.items()):
        for path in files:
            copy_file(LOCAL_PACK / path, destination / path)
        return

    name = package.rsplit("/", 1)[-1]
    url = f"https://registry.npmjs.org/{package}/-/{name}-{PIXI_VERSION}.tgz"
    with urllib.request.urlopen(url, timeout=30) as response:
        data = response.read(3_000_000)
    if base64.b64encode(hashlib.sha512(data).digest()).decode("ascii") != archive_digest:
        raise ValueError(f"{package} {PIXI_VERSION} archive checksum mismatch")
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        for path, (member, _) in files.items():
            target = destination / path
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.extractfile(member) as content:
                target.write_bytes(content.read())


def pack_files(root):
    plugin = checked_file(root, CUBISM_PLUGIN)
    if sha256(plugin) != CUBISM_PLUGIN_SHA256:
        raise ValueError("Expected the Cubism 4 adapter from pixi-live2d-display 0.4.0")
    model_root = (root / "models").resolve(strict=True)
    if model_root.parent != root:
        raise ValueError("Model directory is outside the call stage pack")
    files = [Path("models") / file for file in model_files(model_root)]
    files.extend(LOCAL_FILES)
    for package, (_, pixi_files) in PIXI_PACKAGES.items():
        for path, (_, digest) in pixi_files.items():
            if sha256(checked_file(root, path)) != digest:
                raise ValueError(f"{package} {PIXI_VERSION} checksum mismatch for {path}")
            files.append(path)
    return files


def import_pack(source):
    runtime = (source / "runtime").resolve(strict=True)
    model_root = (runtime / "assets/models/live2d").resolve(strict=True)
    if not model_root.is_relative_to(runtime) or not runtime.is_relative_to(source):
        raise ValueError("Amadeus model directory is outside the supplied installation")
    files = model_files(model_root)
    with tempfile.TemporaryDirectory(prefix=".call-stage-", dir=LOCAL_PACK.parent) as work:
        pending = Path(work) / "pending"
        for file in files:
            copy_file(checked_file(model_root, file), pending / "models" / file)
        for destination, relative in LOCAL_FILES.items():
            copy_file(checked_file(runtime, relative), pending / destination)
        # The Cubism 4 adapter declares Pixi 6 peers. The interpreter add-on
        # lets Pixi sync shader uniforms under a content security policy.
        for package, (digest, pixi_files) in PIXI_PACKAGES.items():
            install_pixi(package, digest, pixi_files, pending)
        for relative in pack_files(pending):
            checked_file(pending, relative)

        previous = Path(work) / "previous"
        if LOCAL_PACK.exists():
            LOCAL_PACK.rename(previous)
        try:
            pending.rename(LOCAL_PACK)
        except OSError:
            if previous.exists():
                previous.rename(LOCAL_PACK)
            raise
    print(f"Imported {len(ROLES)} characters and {len(OUTFITS)} outfits each into {LOCAL_PACK}")


def stage_pack(destination):
    if not LOCAL_PACK.exists():
        return
    for relative in pack_files(LOCAL_PACK):
        copy_file(checked_file(LOCAL_PACK, relative), destination / relative)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, nargs="?", help="Path to the AmadeusYukino folder")
    parser.add_argument("--stage-to", type=Path, help="Copy the installed pack into an app stage")
    args = parser.parse_args()
    if (args.source is None) == (args.stage_to is None):
        parser.error("provide either an AmadeusYukino folder or --stage-to")
    if args.stage_to is not None and not LOCAL_PACK.parent.exists():
        return
    try:
        LOCAL_PACK.parent.mkdir(parents=True, exist_ok=True)
        with (LOCAL_PACK.parent / ".call-stage.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if args.source is not None:
                import_pack(args.source.expanduser().resolve(strict=True))
            else:
                stage_pack(args.stage_to)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Call stage assets: {error}\n")


if __name__ == "__main__":
    main()
