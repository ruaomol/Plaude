"""Read-only Pi skill adapters for the explicitly integrated motion libraries.

Sources are pinned build inputs. The normal plugin install owns only its own
skills and vendor subtrees; it never repopulates or changes the user's skills.
"""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath

NAMES = ('video-shotcraft', 'mg-styles-15', 'remocn', 'multiplane')
DESCRIPTIONS = {
    'multiplane': 'Render deterministic local HTML motion shots with cut-aware motion blur and 3D depth of field, then use the rendered clips in a Shotcraft/Remotion film.',
    'remocn': 'Compose editable Remotion videos and motion scenes from the pinned local Remocn component registry, exact docs, preview defaults and helper source.',
    'video-shotcraft': 'Create editable product videos and motion shots from pinned Shotcraft recipes, exact Remotion source, real captures, sound design and Motion Workbench.',
    'mg-styles-15': 'Create an editable motion film from 15 MG styles with original prompts, picture/audio source and deterministic rendering.',
}
_VERIFIED = {}


def register(ctx):
    base = Path(__file__).parent
    # Source exports mark Resources; packaged copies mark RuntimeBridge.
    # Suppress only this adapter's entries, never user skills with the same
    # names. A partial vendor tree must still undergo normal validation.
    if not (base / 'Vendor/Creative').exists() and (
        (base / 'PublicEdition.json').is_file() or
        (base.parent / 'PublicEdition.json').is_file()
    ):
        return
    for name in NAMES:
        ctx.register_skill(name, base / 'skills' / name / 'SKILL.md', description=DESCRIPTIONS[name])


def inventory(base=None, *, previous=False):
    base = Path(base) if base is not None else Path(__file__).parent
    root = base / 'Vendor/Creative'
    manifest = root / 'SOURCE.json'
    if not manifest.is_file():
        return None, []
    data = json.loads(manifest.read_text())
    libraries = data.get('libraries', [])
    names = [r.get('name') for r in libraries]
    # Released two/three-library installations may be upgrade destinations;
    # new build inputs must include the complete pinned renderer closure.
    supported = [set(NAMES), set(NAMES[:3]), set(NAMES[:2])] if previous else [set(NAMES)]
    if data.get('version') != 1 or len(names) != len(set(names)) or set(names) not in supported:
        raise ValueError('Invalid creative source manifest')
    records = []
    for library in data['libraries']:
        library_root = root / library['name']
        resolved_root = library_root.resolve()
        verified_parents = set()
        for relative, expected in library['files'].items():
            part = PurePosixPath(relative)
            if not relative or part.is_absolute() or any(piece in ('', '.', '..') for piece in relative.split('/')):
                raise ValueError('Invalid creative source path')
            target = library_root.joinpath(*part.parts)
            parent = target.parent
            # Shared directories are resolved once within this inventory. A
            # later health check revalidates them, including symlink changes.
            if parent not in verified_parents:
                if not parent.resolve().is_relative_to(resolved_root):
                    raise ValueError('Creative source escapes its library')
                verified_parents.add(parent)
            records.append((target, expected))
    return manifest, records


def verified_manifest(base=None):
    """Fail before a partial install if any source, asset or internal link changed.

    Health probes reuse verified bytes only while every owned file's lstat stays
    unchanged. This avoids hashing ~180MB on every ready check.
    """
    base = Path(base) if base is not None else Path(__file__).parent
    return _verify_inventory(base, *inventory(base))


def _verify_inventory(base, manifest, records):
    if manifest is None:
        return b''
    owned = [(base / 'skills' / n / 'SKILL.md', None) for n in NAMES]
    signature = []
    for path, _ in [(manifest, None), *records, *owned]:
        info = path.lstat()
        signature.append((str(path), info.st_size, info.st_mtime_ns, info.st_mode))
    key = str(base.resolve())
    if (cached := _VERIFIED.get(key)) and cached[0] == signature:
        return cached[1]
    content = manifest.read_bytes()
    for path, expected in records:
        if 'symlink' in expected:
            if not path.is_symlink() or os.readlink(path) != expected['symlink'] or not path.resolve().is_relative_to((base / 'Vendor/Creative').resolve()):
                raise ValueError('Invalid creative source link: ' + str(path))
            raw = os.readlink(path).encode()
        else:
            if path.is_symlink() or not path.is_file():
                raise ValueError('Invalid creative source file: ' + str(path))
            raw = path.read_bytes()
        if len(raw) != expected['size'] or hashlib.sha256(raw).hexdigest() != expected['sha256']:
            raise ValueError('Creative source hash mismatch: ' + str(path))
    for path, _ in owned:
        if path.is_symlink() or not path.is_file():
            raise ValueError('Invalid creative skill adapter')
        content += path.read_bytes()
    # One cache entry per source tree, rather than retained content per probe.
    _VERIFIED[key] = (signature, content)
    return content


def install(source, destination, atomic):
    source, destination = Path(source), Path(destination)
    manifest, records = inventory(source)
    if manifest is None:
        return False
    _verify_inventory(source, manifest, records)
    changed = False
    previous = []
    if (destination / 'Vendor/Creative/SOURCE.json').is_file():
        _, previous = inventory(destination, previous=True)
    retained = {str(destination / p.relative_to(source)) for p, _ in records}
    owned = [(source / 'skills' / n / 'SKILL.md', None) for n in NAMES]
    for src, expected in [*records, *owned, (manifest, None)]:
        dst = destination / src.relative_to(source)
        if not dst.parent.resolve().is_relative_to(destination.resolve()):
            raise ValueError('Creative install escapes its plugin directory')
        if expected and 'symlink' in expected:
            target = expected['symlink']
            if dst.is_symlink() and os.readlink(dst) == target:
                continue
            if dst.exists() and dst.is_dir() and not dst.is_symlink():
                raise ValueError('Creative source link collides with directory')
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.unlink(missing_ok=True)
            dst.symlink_to(target)
            changed = True
        else:
            if dst.is_symlink():
                dst.unlink()
            raw = src.read_bytes()
            if not dst.is_file() or dst.read_bytes() != raw:
                atomic(dst, raw)
                changed = True
    # Retire only files identified by the prior app-owned manifest and still
    # byte-identical to that revision. User edits and unrelated files survive.
    for path, expected in previous:
        if str(path) in retained or not path.exists() and not path.is_symlink():
            continue
        if path.is_symlink():
            matches = expected.get('symlink') == os.readlink(path)
        else:
            matches = path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == expected.get('sha256')
        if matches:
            path.unlink()
            changed = True
    return changed


def provenance(name):
    prefix = 'plaude-desktop:'
    if not isinstance(name, str) or not name.startswith(prefix) or name[len(prefix):] not in NAMES:
        return {}
    try:
        manifest = Path(__file__).parent / 'Vendor/Creative/SOURCE.json'
        record = next(r for r in json.loads(manifest.read_text())['libraries'] if r['name'] == name[len(prefix):])
        return {key: record[key] for key in ('repository', 'commit', 'license')}
    except (OSError, ValueError, KeyError, StopIteration):
        return {}
