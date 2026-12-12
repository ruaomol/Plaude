"""Verify a local uniform skin in the application's macOS artwork renderer."""
import argparse
import hashlib
import json
import platform
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
FONTS = Path("/System/Library/Fonts")
CARDS = [
    ("call-speaking", "完整电话", "说话", (34, 111, 443, 563), "#EEE1DA", 330, 270),
    ("screen-guiding", "顶部横岛", "陪看指引", (458, 111, 744, 329), "#EEEAE0", 222, 156),
    ("music-listening", "通话音乐", "戴耳机聆听", (759, 111, 1045, 329), "#EEE7E8", 204, 155),
    ("side-left", "左侧竖岛", "手持放大镜", (458, 344, 744, 563), "#EBE9E1", 179, 150),
    ("side-right", "右侧竖岛", "手持放大镜", (759, 344, 1045, 563), "#EBE9E1", 179, 150),
]


def compile_probe(output):
    # Use the debug image exactly as Scripts/check-clawd-probe.py does.
    subprocess.run(["swift", "build", "-c", "debug", "--product", "Claudex"], cwd=ROOT, check=True)
    products = Path(subprocess.check_output(
        ["swift", "build", "-c", "debug", "--show-bin-path"], cwd=ROOT, text=True
    ).strip())
    module, = (ROOT / ".build").glob("**/Debug/Claudex-p.build/Objects-normal/*/Claudex.swiftmodule")
    objects = [
        f for f in module.parent.glob("*.o")
        if f.name != "PlaudeApp.o" and (ROOT / "Sources/Plaude" / f.with_suffix(".swift").name).is_file()
    ]
    subprocess.run([
        "swiftc", "-parse-as-library", "-target", platform.machine() + "-apple-macos14.0",
        "-I", module.parent, "-I", products, HERE / "NativeSkinProbe.swift",
        *objects, products / "HermesKit.o", products / "OrbSelection.o", products / "PointTakenInk.o",
        "-o", output,
    ], cwd=ROOT, check=True)


def hashes(assets):
    return {svg.name: hashlib.sha256(svg.read_bytes()).hexdigest() for svg in assets.glob("*.svg")}


def snapshot_stats(folder, record):
    name = record["asset"]
    with Image.open(folder / (name + ".png")) as im:
        record["snapshotPixels"] = im.size
        record["opaqueBounds"] = im.getchannel("A").getbbox()
    paths = sorted(folder.glob("frame-" + name + "-*.png"))
    fingerprints, margins, entering = set(), [], []
    for path in paths:
        with Image.open(path) as im:
            box = im.getchannel("A").getbbox()
            if not box:
                raise ValueError(f"{path.name} is blank")
            left, top, right, bottom = box
            edge = min(left, top, im.width - right, im.height - bottom)
            margins.append(edge)
            if edge == 0:
                # In the first 20ms the original window unfolds from below
                # the island. Its bottom edge intentionally enters the camera.
                if name == "screen-opening" and path.name.endswith("-0.png") and bottom == im.height and min(left, top, im.width-right) > 0:
                    entering.append(path.name)
                else:
                    raise ValueError(f"{path.name} touches the viewport at {box} in {im.size}")
            fingerprints.add(hashlib.sha256(im.tobytes()).hexdigest())
    if len(fingerprints) < 2:
        raise ValueError(f"{name} stayed still across {len(paths)} frames")
    return {
        "asset": name, "samples": len(paths), "distinctFrames": len(fingerprints),
        "stepSeconds": 0.12 if len(paths) == 40 else 0.65, "minClearancePixels": min(margins),
        "windowEntranceAtLowerEdge": entering,
    }


def compact_phone_bounds(folder):
    groups = {}
    clipped = []
    for path in sorted(folder.glob("camera-*.png")):
        with Image.open(path) as image:
            left, top, right, bottom = image.getchannel("A").getbbox()
            margins = [left, top, image.width-right, image.height-bottom]
        group = path.stem.removeprefix("camera-").rsplit("-", 1)[0]
        record = groups.setdefault(group, {"samples": 0, "minimumClearanceLTRB": margins})
        record["samples"] += 1
        record["minimumClearanceLTRB"] = [min(x, y) for x, y in zip(record["minimumClearanceLTRB"], margins)]
        if min(margins) <= 0:
            clipped.append((path.name, margins))
    if clipped:
        raise ValueError(f"Compact phone bounds reached in {len(clipped)} snapshots: {clipped[:8]}")
    return groups


def label(drawing, xy, text, size, fill, bold=False):
    font = ImageFont.truetype(str(FONTS / ("STHeiti Medium.ttc" if bold else "STHeiti Light.ttc")), size)
    top = drawing.textbbox((0, 0), text, font=font)[1]
    drawing.text((xy[0], xy[1] - top), text, fill=fill, font=font)


def render_board(title, folder, output):
    width, height = 1080, 600
    base = Image.new("RGBA", (width, height), "#F8F5EE")
    draw = ImageDraw.Draw(base)
    label(draw, (35, 37), title, 42, "#382F31", True)
    label(draw, (810, 54), "小 C  /  通话与灵动岛", 22, "#635556")
    parts = []
    for name, heading, detail, rect, color, max_w, max_h in CARDS:
        x, y, right, bottom = rect
        draw.rounded_rectangle(rect, radius=15, fill=color)
        label(draw, (x+20, y+20), heading, 24 if name == "call-speaking" else 20, "#3D3436", True)
        label(draw, (right-16-14*len(detail), y+24), detail, 14, "#645454")
        paths = [folder / (name + ".png")] + [folder / f"frame-{name}-{i}.png" for i in range(40)]
        frames = []
        boxes = []
        for path in paths:
            with Image.open(path) as image:
                frame = image.convert("RGBA")
            frames.append(frame)
            boxes.append(frame.getchannel("A").getbbox())
        # Use one fixed camera for the entire sequence to preserve native body and grip movement.
        crop = (min(b[0] for b in boxes), min(b[1] for b in boxes),
                max(b[2] for b in boxes), max(b[3] for b in boxes))
        w, h = crop[2]-crop[0], crop[3]-crop[1]
        scale = min(max_w/w, max_h/h)
        size = round(w*scale), round(h*scale)
        origin = round((x+right-size[0])/2), round((y+bottom-size[1])/2) + (21 if name == "call-speaking" else 17)
        parts.append(([f.crop(crop).resize(size, Image.Resampling.LANCZOS) for f in frames], origin))

    def compose(index):
        board = base.copy()
        for frames, origin in parts:
            board.alpha_composite(frames[index], origin)
        return board.convert("RGB")

    compose(0).save(output / "preview.png", optimize=True)
    movie = [compose(i+1) for i in range(40)]
    swatches = Image.new("RGB", (width//4, height//4*8))
    for index, image in enumerate(movie[::5]):
        swatches.paste(image.resize((width//4, height//4)), (0, index*height//4))
    palette = swatches.quantize(colors=252, dither=Image.Dither.NONE)
    frames = [image.quantize(palette=palette, dither=Image.Dither.NONE) for image in movie]
    frames[0].save(output / "motion.gif", save_all=True, append_images=frames[1:], loop=0,
                   duration=120, optimize=True, disposal=1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("skin", type=Path, help="Skin directory containing assets/")
    parser.add_argument("title", help="Chinese character and costume title on the motion board")
    parser.add_argument("output", type=Path, help="Destination for preview.png, motion.gif and verification.json")
    args = parser.parse_args()
    assets = args.skin.resolve() / "assets"
    initial = hashes(assets)
    if not initial:
        parser.error(f"No SVGs in {assets}")
    with tempfile.TemporaryDirectory(prefix="clawd-skin-") as scratch:
        tmp = Path(scratch)
        binary, frames = tmp / "probe", tmp / "frames"
        compile_probe(binary)
        # Keep frame scrubbing and real-time WebKit continuity checks in independent processes.
        for mode in ["framing", "capture", "verify"]:
            subprocess.run([binary, assets, frames, mode], cwd=ROOT, check=True)
            if mode == "framing":
                phone_bounds = compact_phone_bounds(frames)
        if hashes(assets) != initial:
            raise ValueError("SVGs changed during sampling. Rerun the probe with the final artwork.")
        report = json.loads((frames / "verification.json").read_text())
        report["skin"] = args.skin.name
        report["compactPhoneBounds"] = phone_bounds
        report["nativeFrameSamples"] = []
        for record in report["assets"]:
            record["sha256"] = initial["clawd-" + record["asset"] + ".svg"]
            report["nativeFrameSamples"].append(snapshot_stats(frames, record))
        staged = tmp / "export"
        staged.mkdir()
        render_board(args.title, frames, staged)
        (staged / "verification.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
        args.output.mkdir(parents=True, exist_ok=True)
        for name in ["preview.png", "motion.gif", "verification.json"]:
            (args.output / name).write_bytes((staged / name).read_bytes())
        print(f"{len(report['assets'])} assets verified. Results in {args.output.resolve()}")


if __name__ == "__main__":
    main()
