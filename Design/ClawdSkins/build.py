"""Export the uniform onto the actual macOS call rigs and package the offline preview."""
import argparse
import json
from copy import deepcopy
from pathlib import Path
from xml.etree import ElementTree as ET

HERE = Path(__file__).resolve().parent
ORIGINAL = HERE.parents[1] / "Resources" / "Clawd"
NS = "http://www.w3.org/2000/svg"
ET.register_namespace("", NS)


def tag(name):
    return f"{{{NS}}}{name}"


class Costume:
    def __init__(self, folder):
        self.folder = folder
        self.settings = json.loads((folder / "skin.json").read_text())
        self.material_palette = [
            tuple(int(value[index:index + 2], 16) for index in (1, 3, 5))
            for value in self.settings.get("materialPalette", [])
        ]
        groups = ET.parse(folder / "costume.svg").findall(".//{*}defs/{*}g")
        self.pieces = {group.get("id"): group for group in groups}

    def _material_color(self, value):
        """Snap costume fills to the same restrained pixel palette as Clawd.

        The source costumes intentionally keep extra study colors. Exported
        call art uses a small, role-specific palette so hair, cloth and the
        phone read as one hand-drawn sprite instead of a smooth texture pasted
        over the coral body. Keeping this at export time also gives Android the
        exact same authored pixels as the macOS renderer.
        """
        if not self.material_palette or not value or not value.startswith("#"):
            return value
        raw = value[1:]
        if len(raw) != 6:
            return value
        try:
            color = tuple(int(raw[index:index + 2], 16) for index in (0, 2, 4))
        except ValueError:
            return value
        nearest = min(
            self.material_palette,
            key=lambda candidate: sum((channel - target) ** 2 for channel, target in zip(color, candidate)),
        )
        return "#" + "".join(f"{channel:02X}" for channel in nearest)

    def _harmonize(self, node):
        for key in ("fill", "stroke"):
            if key in node.attrib:
                node.set(key, self._material_color(node.get(key)))
        for child in node:
            self._harmonize(child)
        return node

    def piece(self, name, mirror=False):
        art = deepcopy(self.pieces[name])
        self._harmonize(art)
        art.set("class", (art.get("class", "") + " skin-piece").strip())
        art.set("shape-rendering", "crispEdges")
        art.set("transform", "translate(15 0) scale(-.25 .25)" if mirror else "scale(.25)")
        return art

    def hair(self, name, family, mirror):
        # The right-side rig reverses its entire SVG. Compensate there so a
        # side part, bun or ribbon stays on the wearer's anatomical side.
        flip = mirror != self.settings.get("flipHair", False)
        variant = f"{family}-{name}"
        if variant in self.pieces:
            return self.piece(variant, flip)
        art = self.piece(name, flip)
        if name == "bob":
            # Geometry also renders in AppKit's static SVG decoder. Phone art
            # shares a camera with the top island when a regular call is folded.
            default = "translate(0 2.65) scale(1 .67)" if family == "screen" else ""
            compact = self.settings.get(f"{family}CrownTransform", default)
            if compact:
                art.set("transform", compact + " " + art.get("transform"))
        return art

    def desktop_hair(self, name, mode="standard", mirror=False):
        flip = mirror != self.settings.get("flipHair", False)
        art = self.piece(name, flip)
        if name == "bob":
            # Desktop SVGs use full headroom and never share the shallow call
            # top-island crop; strip call-only CSS/helper nodes so AppKit's
            # static CoreSVG decoder also renders the full crown cleanly.
            for child in list(art):
                local = child.tag.split("}")[-1]
                if local == "style" or child.get("class") == "yukino-corner-locks":
                    art.remove(child)
            if mode == "hat":
                compact = self.settings.get("hatCrownTransform", "")
                if compact:
                    art.set("transform", compact + " " + art.get("transform"))
            elif mode == "sploot":
                compact = self.settings.get("sleepCrownTransform", "")
                if compact:
                    art.set("transform", compact + " " + art.get("transform"))
        return art

    def desktop_cuff(self, side="left", extra_transform=""):
        art = self.piece("cuff", mirror=(side == "right"))
        art.attrib.pop("id", None)
        if extra_transform:
            art.set("transform", extra_transform + " " + art.get("transform"))
        return art


def draw(src, costume):
    svg = ET.parse(src).getroot()
    family = src.stem.split("-")[1]
    palette = costume.settings
    svg.set("data-skin", palette["id"])
    # Insert the costume in the torso's own moving coordinate system. The eye
    # renderer owns #eyes-js and may replace all of its children at any time.
    torso = svg.find(".//{*}rect[@x='2'][@y='6'][@width='11'][@height='7']")
    parent = next(g for g in svg.iter() if torso in list(g))
    index = list(parent).index(torso) + 1
    mirror = svg.get("data-side-edge") == "right"
    parent.insert(index, costume.hair("bob", family, mirror))
    jacket = "over-rim-collar" if family == "screen" else "uniform"
    parent.insert(index + 1, costume.piece(jacket, mirror))

    style = svg.find(".//{*}style")
    # Keep articulation local; these tiny follow-through movements inherit the
    # rig's larger tilt, gaze and breathing rather than driving the body twice.
    style.text += """
/* The host sprite is a deliberately compact pixel drawing. Keep every skin
   on that same grid and soften the costume's contrast as one material layer.
   This is intentionally scoped to authored skins so the original Clawd art
   keeps its existing colors and renderer behavior. */
svg[data-skin]{shape-rendering:crispEdges}
svg[data-skin] .skin-piece{shape-rendering:crispEdges;filter:saturate(.93) contrast(.97)}
svg[data-skin] .skin-piece path,svg[data-skin] .skin-piece rect{shape-rendering:crispEdges}
.hair-tips{transform-origin:30px 26px;animation:tips-follow 5.2s ease-in-out infinite}
.ribbon{transform-origin:30px 43px;animation:tie-settle 4s ease-in-out infinite}
.call-speaking .ribbon,[data-screen-state="speaking"] .ribbon,[data-motion="speaking"] .ribbon{animation-duration:1.5s}
.call-thinking .hair-tips,[data-motion="focusing"] .hair-tips{animation-duration:4s}
@keyframes tips-follow{0%,100%{transform:translateY(0)}48%{transform:translateY(.36px) rotate(.65deg)}}
@keyframes tie-settle{0%,100%{transform:rotate(0)}55%{transform:rotate(2deg)}}
@media(prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
"""
    if family == "call":
        svg.remove(svg.find("{*}g[@id='shadow-js']"))
        arm = parent.find("{*}rect[@id='call-left-arm']")
        group = ET.Element(tag("g"), {"id": arm.attrib.pop("id")})
        parent.insert(list(parent).index(arm), group)
        parent.remove(arm)
        group.append(arm)
        group.append(costume.piece("cuff"))
        hand = svg.find("{*}g[@class='call-hand']")
        claw = hand.find("{*}rect")
        hand[:] = [costume.piece("receiver"), claw]
        # Leave the short coral pincer outside the sleeve, in front of the receiver.
        ET.SubElement(hand, tag("path"), d="M12 9h.6v2H12z", fill=costume._material_color(palette["cuff"]))
        # Fit the status marks beside the coiffure in the narrow phone crops.
        signal = svg.find("{*}path[@class='call-signal']")
        if signal is not None:
            signal.set("d", "M16.5 4.25h.85v.85h.85v1.7h-.85V5.1h-.85Z")
        dots = svg.findall(".//{*}rect[@class='call-dot']")
        for index, dot in enumerate(dots):
            dot.set("x", str(13.75 + index * 1.6))
            dot.set("y", "4.15")
        mouth = parent.find("{*}rect[@class='call-mouth']")
        if mouth is not None:
            mouth.attrib.update(x="7", y="9.85", width="1.65", height=".65")
            style.text += ".call-mouth{transform-origin:7.8px 10.18px}\n"
    elif family == "screen":
        for name, d, trim in [
            ("left-claw", "M.65 9.3H2.9v1H.65z", "M.65 10.05h2.25v.45H.65z"),
            ("right-claw", "M12.1 9.3h2.25v1H12.1z", "M12.1 10.05h2.25v.45H12.1z"),
        ]:
            sleeve = svg.find(f".//{{*}}g[@class='{name}']")
            ET.SubElement(sleeve, tag("path"), d=d, fill=palette["blazer"])
            ET.SubElement(sleeve, tag("path"), d=trim, fill=palette["cuff"])
        # A quiet, rose-tinted accent on the real window, with its content intact.
        detail = svg.find(".//{*}path[@class='detail']")
        detail.set("stroke", costume._material_color(palette["accent"]))
    elif family == "side":
        # Keep the local animation clocks continuous across activity changes.
        style.text = style.text.replace(',[data-motion="speaking"] .ribbon', '')
        style.text = style.text.replace(',[data-motion="focusing"] .hair-tips', '')
        arm = parent.find("{*}rect[@x='0']")
        parent.insert(list(parent).index(arm) + 1, costume.piece("cuff"))
        scan = svg.find(".//{*}g[@class='scan']")
        lens = scan.find("{*}circle")
        lens.set("stroke", costume._material_color(palette["lensRim"]))
        lens.set("fill", costume._material_color(palette["lensGlass"]))
        scan[0].set("stroke", costume._material_color(palette["lensHandle"]))
        # The lens and the cuff travel with the same grip.
        ET.SubElement(scan, tag("path"), d="M12.65 9.35h.65v1.35h-.65z", fill=costume._material_color(palette["cuff"]))
    else:
        svg.remove(svg.find("{*}ellipse"))
        headphones = parent.find("{*}g[@class='headset']")
        headphones[:] = [costume.piece("headphones")]
        left = parent.find("{*}rect[@x='0']")
        parent.insert(list(parent).index(left) + 1, costume.piece("cuff"))
    # Locks in front of the jacket shoulder, behind the hand-held prop and
    # headphone cups. Keep the entire lock on the follow-through transform.
    foreground = {"music": "headset", "screen": "gaze"}.get(family)
    if foreground:
        anchor = parent.find(f"{{*}}g[@class='{foreground}']")
    elif family == "side":
        anchor = parent.find("{*}g[@id='side-gaze']")
    else:
        anchor = parent.find("{*}g[@id='eyes-js']")
    parent.insert(list(parent).index(anchor), costume.hair("locks", family, mirror))
    ET.indent(svg, space="  ")
    return ET.tostring(svg, encoding="unicode") + "\n"


def compact_phone(artwork):
    """Keep the phone and costume mounted while the narrow island changes pose."""
    def phone(state):
        return ET.fromstring(artwork[f"clawd-call-{state}.svg"])

    svg = phone("listening")
    svg.attrib.update({"viewBox": "-2.5 -1 22 22", "data-side-phone": "", "data-motion": "listening"})
    svg.find("{*}g[@class='call-hand']").attrib.pop("shape-rendering", None)

    status_nodes = [
        ("speaking", ".//{*}rect[@class='call-mouth']", svg.find(".//{*}g[@class='breathe-anim']")),
        ("dialing", "{*}path[@class='call-signal']", svg),
        ("transcribing", "{*}g[@fill='#AAA79E']", svg),
    ]
    for state, path, parent in status_nodes:
        marker = phone(state).find(path)
        marker.set("data-phone-status", state)
        parent.append(marker)

    style = svg.find("{*}defs/{*}style")
    style.text += """
/* Keep breathing on its own clock. Activity animates the outer posture,
   hand and features, so successive utterances don't reset the whole figure. */
.breathe-anim{animation-name:compact-breathe}
@keyframes compact-breathe{50%{transform:translateY(.22px)}}
svg[data-side-phone] .ribbon{animation-duration:4s}
[data-phone-status]{display:none}
[data-motion="dialing"] [data-phone-status="dialing"],
[data-motion="transcribing"] [data-phone-status="transcribing"],
[data-motion="speaking"] [data-phone-status="speaking"]{display:inline}
[data-motion="dialing"] .call-hand{animation:call-dial .72s ease-in-out infinite}
.call-signal{animation:call-signal 1.4s ease-out infinite}
[data-motion="receiving"] #body-js{transform-origin:12px 13px;animation:call-attend 2s ease-in-out infinite}
[data-motion="receiving"] #eyes-js{transform:translate(.55px,.1px)}
[data-motion="receiving"] .call-hand{animation:call-attend 2s ease-in-out infinite}
.call-dot{animation:call-dots 1.2s ease-in-out infinite}
.call-dot:nth-child(2){animation-delay:.16s}
.call-dot:nth-child(3){animation-delay:.32s}
[data-motion="speaking"] #body-js,[data-motion="speaking"] .call-hand{animation:call-talk 1.5s ease-in-out infinite}
.call-mouth{transform-origin:7.8px 10.18px;animation:call-mouth .34s steps(2,end) infinite}
[data-motion="thinking"] #eyes-js{animation:call-think-eyes 4s ease-in-out infinite}
[data-motion="thinking"] #call-left-arm{transform-origin:2px 10px;animation:call-chin 4s ease-in-out infinite}
[data-motion="thinking"] #body-js{transform-origin:8px 13px;animation:call-consider 4s ease-in-out infinite}
[data-motion="working"] #eyes-js{animation:call-scan 3.6s ease-in-out infinite}
[data-motion="working"] #call-left-arm{transform-origin:2px 10px;animation:call-work-tap 1.6s ease-in-out infinite}
[data-motion="working"] #body-js{transform-origin:8px 13px;animation:call-work-lean 3.6s ease-in-out infinite}
[data-motion="typing"] #eyes-js{animation:call-read 3s ease-in-out infinite}
[data-motion="typing"] #call-left-arm{animation:call-tap 1.5s steps(2,end) infinite}
[data-motion="task-completed"] #call-left-arm{transform-origin:2px 10px;animation:call-done-claw 1.2s ease-in-out 1}
[data-motion="task-completed"] #body-js,[data-motion="task-completed"] .call-hand{animation:call-done-nod 1.2s ease-in-out 1}
[data-motion="task-completed"] #eyes-js{transform-origin:8px 9px;animation:call-done-eyes 1.2s ease-in-out 1}
[data-motion="ended"] .call-hand{animation:none;transform:translateY(2px) rotate(14deg)}
"""
    ET.indent(svg, space="  ")
    return ET.tostring(svg, encoding="unicode") + "\n"


DESKTOP_HAT_POSES = set()

DESKTOP_EARLY_LOCKS_POSES = {
    "clawd-about-hero.svg",
    "clawd-aegyo-shy.svg",
    "clawd-coffee-hand.svg",
    "clawd-idle-reading.svg",
    "clawd-headphones-groove.svg",
    "clawd-working-building.svg",
    "clawd-working-debugger.svg",
    "clawd-working-sweeping.svg",
    "clawd-notification.svg",
}

DESKTOP_SKIN_CSS = """
svg[data-skin]{shape-rendering:crispEdges}
svg[data-skin] .skin-piece{shape-rendering:crispEdges;filter:saturate(.93) contrast(.97)}
svg[data-skin] .skin-piece path,svg[data-skin] .skin-piece rect{shape-rendering:crispEdges}
.hair-tips{transform-origin:30px 26px;animation:tips-follow 5.2s ease-in-out infinite}
.ribbon{transform-origin:30px 43px;animation:tie-settle 4s ease-in-out infinite}
@keyframes tips-follow{0%,100%{transform:translateY(0)}48%{transform:translateY(.36px) rotate(.65deg)}}
@keyframes tie-settle{0%,100%{transform:rotate(0)}55%{transform:rotate(2deg)}}
@media(prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
"""


def _local(el):
    return el.tag.split("}")[-1]


def _ensure_style(svg):
    style = svg.find(".//{*}style")
    if style is not None:
        if style.text is None:
            style.text = ""
        return style
    defs = svg.find("{*}defs")
    if defs is None:
        defs = ET.Element(tag("defs"))
        svg.insert(0, defs)
    style = ET.SubElement(defs, tag("style"))
    style.text = ""
    return style


def _build_defs_set(svg):
    defs = svg.find("{*}defs")
    return set(defs.iter()) if defs is not None else set()


def _parent_map(svg):
    return {child: parent for parent in svg.iter() for child in parent}


def _find_rendered_torso(svg, defs_set):
    for el in svg.iter():
        if el in defs_set or _local(el) != "rect":
            continue
        if (el.get("x") == "2" and el.get("y") == "6"
                and el.get("width") == "11" and el.get("height") == "7"):
            return el, "canonical"
    for el in svg.iter():
        if el in defs_set or _local(el) != "rect":
            continue
        if (el.get("x") == "1" and el.get("y") == "10"
                and el.get("width") == "13" and el.get("height") == "5"):
            return el, "sploot"
    raise ValueError("Could not locate rendered torso rect")


def _has_horizontal_flip(node, parents):
    cur = node
    while cur is not None:
        if "scale(-1" in cur.get("transform", ""):
            return True
        cur = parents.get(cur)
    return False


def _is_leg_rect(el):
    return (_local(el) == "rect"
            and el.get("width") == "1"
            and el.get("x") in ("3", "5", "9", "11")
            and el.get("y") in ("11", "12", "13"))


def _is_leg_group(el):
    if _local(el) != "g" or len(el) == 0:
        return False
    return all(_is_leg_rect(ch) for ch in el)


def _move_trailing_legs_before_torso(svg, torso, parents, name):
    parent = parents[torso]
    torso_idx = list(parent).index(torso)
    trailing = [ch for ch in list(parent)[torso_idx + 1:] if _is_leg_rect(ch) or _is_leg_group(ch)]
    for node in trailing:
        parent.remove(node)
    insert_at = list(parent).index(torso)
    for offset, node in enumerate(trailing):
        parent.insert(insert_at + offset, node)
    if name == "clawd-notification.svg":
        # Two static right legs live after #accessory-anchor and .body-breathe;
        # moving each ahead of its sibling lets the pleated skirt hem overlap y=13..13.5 cleanly.
        for el in list(svg.iter()):
            if _local(el) != "g":
                continue
            children = list(el)
            for child in children:
                if _is_leg_rect(child) and child.get("x") in ("9", "11"):
                    idx = list(el).index(child)
                    if idx > 0 and _local(el[idx - 1]) == "g":
                        el.remove(child)
                        el.insert(idx - 1, child)


def _in_clipped_or_shadow(el, parents):
    if el.get("fill", "").upper() == "#A85A3A":
        return True
    cur = el
    while cur is not None:
        if cur.get("clip-path") or cur.get("fill", "").upper() == "#A85A3A":
            return True
        cur = parents.get(cur)
    return False


def _decorate_desktop_arms(svg, costume, defs_set, name):
    parents = _parent_map(svg)
    arm_rects = []
    for el in svg.iter():
        if el in defs_set or _local(el) != "rect":
            continue
        if _in_clipped_or_shadow(el, parents):
            continue
        x, y, w, h = el.get("x"), el.get("y"), el.get("width"), el.get("height")
        if y == "9" and h == "2":
            if x in ("0", "-1.5", "-1") and w in ("2", "3", "4.5", "5.5"):
                extra = "translate(-1 0)" if x == "-1" else ""
                arm_rects.append((el, "left", extra))
            elif x in ("13", "12", "14") and w in ("2", "3"):
                extra = "translate(1 0)" if x == "14" else ""
                arm_rects.append((el, "right", extra))
        elif h == "2" and w == "2":
            if x == "-1" and y == "13":
                arm_rects.append((el, "left", "translate(-1 4)"))
            elif x == "14" and y == "13":
                arm_rects.append((el, "right", "translate(1 4)"))
            elif x == "13" and y == "11":
                arm_rects.append((el, "right", "translate(0 2)"))

    for rect, side, extra in arm_rects:
        parent = parents[rect]
        cuff = costume.desktop_cuff(side=side, extra_transform=extra)
        smil = [ch for ch in list(rect) if _local(ch) in ("animateTransform", "animate", "set")]
        has_own_motion = bool(rect.get("class") or rect.get("transform") or smil)
        idx = list(parent).index(rect)
        if has_own_motion:
            wrapper = ET.Element(tag("g"))
            for attr in ("id", "class", "transform"):
                if attr in rect.attrib:
                    wrapper.set(attr, rect.attrib.pop(attr))
            for anim in smil:
                rect.remove(anim)
                wrapper.append(anim)
            parent.remove(rect)
            parent.insert(idx, wrapper)
            wrapper.append(rect)
            wrapper.append(cuff)
        else:
            parent.insert(idx + 1, cuff)


def _is_foreground_eye_or_mouth(el):
    el_id = el.get("id", "")
    el_cls = el.get("class", "")
    el_fill = (el.get("fill") or "").lower()
    if el_id in ("eyes-js", "eyes-doze", "eyes-color-group"):
        return True
    if any(tok in el_cls for tok in ("eye", "blink", "yawn-mouth", "od-hat", "cap-sway")):
        return True
    if _local(el) == "g" and el_fill in ("#000", "#000000", "none"):
        # Bare eye group like <g fill="#000000"><rect x="4" y="8" .../></g>
        for ch in el.iter():
            if _local(ch) in ("polyline", "path"):
                return True
            if _local(ch) == "rect" and ch.get("y") in ("8", "8.5", "8.8", "9"):
                return True
    return False


def _find_locks_index(parent, after_uniform_idx, name):
    if name in DESKTOP_EARLY_LOCKS_POSES:
        return after_uniform_idx
    children = list(parent)
    if name == "clawd-working-carrying.svg":
        for i in range(after_uniform_idx, len(children)):
            ch = children[i]
            if _local(ch) == "rect" and ch.get("x") == "13" and ch.get("y") == "7":
                return i
    for i in range(after_uniform_idx, len(children)):
        if _is_foreground_eye_or_mouth(children[i]):
            return i
    return len(children)


def _prepend_transform(el, prefix):
    existing = (el.get("transform") or "").strip()
    el.set("transform", f"{prefix} {existing}".strip())


def _replace_children_svg(el, fragment):
    wrapper = ET.fromstring(f'<g xmlns="{NS}">{fragment}</g>')
    el[:] = list(wrapper)


def _recolor_tree(el, color_map):
    for node in el.iter():
        for attr in ("fill", "stroke"):
            val = node.get(attr)
            if val and val.upper() in color_map:
                node.set(attr, color_map[val.upper()])


def _apply_character_props(svg, name, costume, defs_set):
    """Replace mismatched Clawd-only props (cowboy hat/cig/whiskey, hard hat/anvil,
    gangster gold chain/shades/cigar, bulky wizard hat, delivery cap) with authentic
    Oregairu character motifs aligned cleanly to each girl's exact costume geometry:
    - Yukino Yukinoshita: Pan-san panda, Darjeeling black tea, classic literature,
      falling snowflakes, slim reading frames, charcoal academy leather bag.
    - Yui Yuigahama: Sabure dog charm, homemade cookies & baking whisk, strawberry
      milk tea, warm sunny sparkles (preserving her iconic left pink bun 100%).
    - Iroha Isshiki: Student-council approval stamp & cupcake/dossier, iced cafe
      latte, playful little-devil floating heart sparkles, rose-ribbon satchel.
    """
    skin_id = costume.settings["id"]

    if name == "clawd-outlaw-bender.svg":
        # Never put a cowboy hat or cigarette on any of the three girls; keep their
        # canonical hairstyles (honey-tea bob / black long straight / pink bun) intact.
        hat = svg.find(".//{*}g[@class='od-hat']")
        if hat is not None:
            hat[:] = []
            hat.attrib.pop("transform", None)

        cig = svg.find(".//{*}g[@class='od-cig']")
        if cig is not None:
            cig[:] = []

        # Replace the whiskey bottle in the sipping hand (.bd-bottle) with each girl's
        # canonical Oregairu drink!
        bottle = svg.find(".//{*}g[@class='bd-bottle']")
        if bottle is not None:
            if skin_id == "iroha-uniform":
                # Stylish iced caramel cafe latte cup with straw & pink sleeve.
                _replace_children_svg(bottle, """
                <rect x="14.7" y="8.2" width="2.4" height="3.6" fill="#F1E8DF"/>
                <rect x="14.7" y="9.4" width="2.4" height="1.5" fill="#E4B6B8"/>
                <rect x="14.5" y="7.8" width="2.8" height="0.6" fill="#F1E8DF"/>
                <rect x="15.7" y="6.2" width="0.5" height="1.7" fill="#AB5C5C"/>
                <rect x="15.5" y="9.8" width="0.8" height="0.7" fill="#AB5C5C"/>
                """)
            elif skin_id == "yukino-uniform":
                # Refined porcelain Darjeeling black-tea cup & saucer with delicate steam.
                _replace_children_svg(bottle, """
                <rect x="14.6" y="8.6" width="2.5" height="2.4" fill="#F3F2F4"/>
                <rect x="14.9" y="8.6" width="1.9" height="0.6" fill="#A75150"/>
                <rect x="17.1" y="9.1" width="0.6" height="1.3" fill="#D9D4D2"/>
                <rect x="14.2" y="11.0" width="3.3" height="0.5" fill="#D9D4D2"/>
                <rect x="15.2" y="9.6" width="1.3" height="0.4" fill="#A75150"/>
                <rect x="15.5" y="7.1" width="0.5" height="0.8" fill="#C4E2F3" opacity="0.85"/>
                """)
            else:
                # Yui: cute strawberry pearl milk-tea bottle with straw.
                _replace_children_svg(bottle, """
                <rect x="14.7" y="8.2" width="2.4" height="3.6" fill="#F0C5BB"/>
                <rect x="14.7" y="10.7" width="2.4" height="1.1" fill="#78464C"/>
                <rect x="14.5" y="7.8" width="2.8" height="0.6" fill="#F3F1EE"/>
                <rect x="15.7" y="6.2" width="0.5" height="1.7" fill="#AD5B59"/>
                <rect x="15.3" y="9.1" width="1.2" height="0.9" fill="#F3F1EE"/>
                """)

        # Tint sleepy Zzz particles softly per character.
        for g in svg.findall(".//{*}g[@fill='#9AB8D8']"):
            g.set("fill", "#E9C1C4" if skin_id == "iroha-uniform" else "#A2BAC8" if skin_id == "yukino-uniform" else "#F0C5BB")

    elif name == "clawd-working-building.svg":
        # Remove the construction hard hat completely so their iconic hair/bun is never obscured.
        helmet = svg.find(".//{*}g[@id='helmet']")
        if helmet is not None:
            helmet[:] = []
            helmet.attrib.pop("transform", None)

        # Replace the metal anvil at translate(17, 13) with a character-canonical work prop!
        anvil = svg.find(".//{*}g[@transform='translate(17, 13)']")
        if anvil is not None:
            if skin_id == "iroha-uniform":
                # Student council document dossier & strawberry cupcake prop.
                _replace_children_svg(anvil, """
                <rect x="0" y="1.6" width="5.2" height="1.4" fill="#F1E8DF"/>
                <rect x="0.3" y="1.9" width="4.6" height="0.5" fill="#E4B6B8"/>
                <rect x="1.2" y="0.2" width="2.8" height="1.4" fill="#E9C1C4"/>
                <rect x="1.6" y="-0.4" width="2.0" height="0.8" fill="#F1E8DF"/>
                <rect x="2.2" y="-1.0" width="0.8" height="0.7" fill="#AB5C5C" class="hot-metal-glow"/>
                """)
            elif skin_id == "yukino-uniform":
                # Stack of Service Club classic books with a mini Pan-san panda sitting on top!
                _replace_children_svg(anvil, """
                <rect x="0" y="1.7" width="5.2" height="1.3" fill="#405566"/>
                <rect x="0.4" y="2.0" width="4.4" height="0.5" fill="#F3F2F4"/>
                <rect x="1.2" y="-0.6" width="2.8" height="2.3" fill="#F3F2F4"/>
                <rect x="1.0" y="-1.2" width="0.9" height="0.8" fill="#2A2A2C"/>
                <rect x="3.3" y="-1.2" width="0.9" height="0.8" fill="#2A2A2C"/>
                <rect x="1.6" y="0.0" width="0.6" height="0.7" fill="#2A2A2C"/>
                <rect x="3.0" y="0.0" width="0.6" height="0.7" fill="#2A2A2C"/>
                <rect x="2.3" y="0.6" width="0.6" height="0.4" fill="#2A2A2C"/>
                <rect x="1.4" y="1.1" width="2.4" height="0.5" fill="#A75150" class="hot-metal-glow"/>
                """)
            else:
                # Yui: homemade cookie baking tray with cute heart cookies!
                _replace_children_svg(anvil, """
                <rect x="0" y="1.8" width="5.4" height="1.2" fill="#78464C"/>
                <rect x="0.4" y="1.2" width="4.6" height="0.8" fill="#F3F1EE"/>
                <rect x="0.9" y="0.3" width="1.5" height="1.0" fill="#D48C8B"/>
                <rect x="2.9" y="0.3" width="1.5" height="1.0" fill="#F0C5BB"/>
                <rect x="1.9" y="-0.2" width="1.4" height="0.9" fill="#AD5B59" class="hot-metal-glow"/>
                """)

        # Replace the iron hammer head with each girl's fitting handheld tool (keeping arm-hammer swing!).
        arm_hammer = svg.find(".//{*}g[@class='arm-hammer']")
        if arm_hammer is not None:
            for ch in list(arm_hammer):
                if _local(ch) == "g" and ch.get("class") is None:
                    if skin_id == "iroha-uniform":
                        # Student-council wooden approval stamp.
                        _replace_children_svg(ch, """
                        <rect x="13.6" y="4.5" width="0.9" height="5.2" fill="#A97962"/>
                        <rect x="12.8" y="3.5" width="2.5" height="1.3" fill="#E4B6B8"/>
                        <rect x="12.8" y="3.2" width="2.5" height="0.5" fill="#AB5C5C"/>
                        """)
                    elif skin_id == "yukino-uniform":
                        # Classic Service Club silver-nib fountain pen / bookmark wand.
                        _replace_children_svg(ch, """
                        <rect x="13.6" y="4.2" width="0.8" height="5.5" fill="#2D3035"/>
                        <rect x="13.5" y="3.2" width="1.0" height="1.2" fill="#D9D4D2"/>
                        <rect x="13.7" y="5.6" width="0.6" height="0.6" fill="#A75150"/>
                        """)
                    else:
                        # Yui: cute wooden baking whisk / spatula.
                        _replace_children_svg(ch, """
                        <rect x="13.6" y="4.8" width="0.9" height="4.9" fill="#D48C8B"/>
                        <rect x="12.9" y="3.3" width="2.3" height="1.7" fill="#F3F1EE"/>
                        <rect x="13.3" y="3.7" width="1.5" height="0.9" fill="#F0C5BB"/>
                        """)

        # Harmonize impact sparks.
        spark_col = "#E9C1C4" if skin_id == "iroha-uniform" else "#C4E2F3" if skin_id == "yukino-uniform" else "#F0C5BB"
        _recolor_tree(svg, {"#FFC107": spark_col})

    elif name == "clawd-working-typing-boss.svg":
        # Remove gangster gold chain, opaque black shades, and cigar so their cute faces
        # and school uniforms remain crisp and authentic!
        for remove_id in ("chain", "glasses"):
            node = svg.find(f".//*[@id='{remove_id}']")
            if node is not None:
                node[:] = []

        # Replace the dollar coin (.coin-sway -> #coin) with each girl's iconic Oregairu mascot charm!
        coin = svg.find(".//*[@id='coin']")
        if coin is not None:
            coin.set("transform", "translate(12.2 10.6) scale(0.22)")
            if skin_id == "iroha-uniform":
                # Playful student-council pink heart emblem charm.
                _replace_children_svg(coin, """
                <rect x="2" y="2" width="4" height="4" fill="#AB5C5C"/>
                <rect x="8" y="2" width="4" height="4" fill="#AB5C5C"/>
                <rect x="1" y="4" width="12" height="4" fill="#E4B6B8"/>
                <rect x="3" y="8" width="8" height="3" fill="#E4B6B8"/>
                <rect x="5" y="11" width="4" height="2" fill="#AB5C5C"/>
                <rect x="3" y="4" width="2" height="2" fill="#F1E8DF"/>
                """)
            elif skin_id == "yukino-uniform":
                # Iconic Pan-san (潘先生) black-and-white panda charm!
                _replace_children_svg(coin, """
                <rect x="1" y="1" width="3" height="3" fill="#2A2A2C"/>
                <rect x="10" y="1" width="3" height="3" fill="#2A2A2C"/>
                <rect x="2" y="3" width="10" height="9" fill="#F3F2F4"/>
                <rect x="3" y="5" width="3" height="3" fill="#2A2A2C"/>
                <rect x="8" y="5" width="3" height="3" fill="#2A2A2C"/>
                <rect x="4" y="6" width="1" height="1" fill="#F3F2F4"/>
                <rect x="9" y="6" width="1" height="1" fill="#F3F2F4"/>
                <rect x="6" y="8" width="2" height="1" fill="#2A2A2C"/>
                <rect x="4" y="11" width="6" height="2" fill="#A75150"/>
                """)
            else:
                # Yui: adorable Sabure (萨布雷) dachshund puppy charm!
                _replace_children_svg(coin, """
                <rect x="1" y="4" width="2" height="6" fill="#78464C"/>
                <rect x="11" y="4" width="2" height="6" fill="#78464C"/>
                <rect x="3" y="3" width="8" height="8" fill="#D48C8B"/>
                <rect x="4" y="7" width="6" height="4" fill="#F0C5BB"/>
                <rect x="4" y="5" width="1.5" height="1.5" fill="#2A2A2C"/>
                <rect x="8.5" y="5" width="1.5" height="1.5" fill="#2A2A2C"/>
                <rect x="6" y="7.5" width="2" height="1.2" fill="#78464C"/>
                """)

        # For Yukino only: add ultra-slim, non-obscuring reading glasses right around her eyes.
        if skin_id == "yukino-uniform":
            glasses = svg.find(".//*[@id='glasses']")
            if glasses is not None:
                glasses.set("transform", "translate(0 0)")
                _replace_children_svg(glasses, """
                <g fill="none" stroke="#6A7C8A" stroke-width="0.32">
                  <rect x="3.1" y="7.7" width="2.8" height="2.5" rx="0.4"/>
                  <rect x="9.1" y="7.7" width="2.8" height="2.5" rx="0.4"/>
                  <rect x="5.9" y="8.7" width="3.2" height="0.25" fill="#6A7C8A" stroke="none"/>
                </g>
                """)

        # Replace cigar with an elegant fountain/gel pen writing floating code wisps.
        cigar = svg.find(".//*[@id='cigarette-rotor']")
        if cigar is not None:
            body_col = "#E4B6B8" if skin_id == "iroha-uniform" else "#405566" if skin_id == "yukino-uniform" else "#F0C5BB"
            tip_col = "#AB5C5C" if skin_id == "iroha-uniform" else "#D9D4D2" if skin_id == "yukino-uniform" else "#AD5B59"
            _replace_children_svg(cigar, f"""
            <rect x="1.2" y="10.2" width="0.8" height="0.6" fill="{tip_col}"/>
            <rect x="2.0" y="10.2" width="2.8" height="0.6" fill="{body_col}"/>
            <rect x="4.8" y="10.2" width="0.7" height="0.6" fill="{tip_col}"/>
            """)

        smoke = svg.find(".//*[@id='codesmoke']")
        if smoke is not None:
            smoke.set("fill", "#AB5C5C" if skin_id == "iroha-uniform" else "#6A7C8A" if skin_id == "yukino-uniform" else "#AD5B59")

    elif name == "clawd-working-wizard.svg":
        # Replace bulky wizard hat with lightweight floating character-signature aura above
        # their hair — ZERO floating hat mismatch, ZERO clipping with Yukino's hair or Yui's bun!
        hat = svg.find(".//*[@id='wizard-hat-fit']")
        if hat is not None:
            hat.set("transform", "translate(0, 0)")
            if skin_id == "iroha-uniform":
                # Playful "little devil" floating pink hearts & twin sparkles above her bob.
                _replace_children_svg(hat, """
                <g class="hat-tilt">
                  <g class="hat-crown-magic">
                    <g class="hat-stars-magic">
                      <rect x="5.6" y="0.8" width="1.1" height="1.1" fill="#AB5C5C"/>
                      <rect x="7.8" y="0.8" width="1.1" height="1.1" fill="#AB5C5C"/>
                      <rect x="5.1" y="1.5" width="4.3" height="1.0" fill="#E4B6B8"/>
                      <rect x="5.8" y="2.4" width="2.9" height="0.7" fill="#E4B6B8"/>
                      <rect x="6.7" y="3.0" width="1.1" height="0.6" fill="#AB5C5C"/>
                      <rect x="3.2" y="1.8" width="0.8" height="0.8" fill="#F1E8DF"/>
                      <rect x="11.0" y="1.6" width="0.8" height="0.8" fill="#E9C1C4"/>
                    </g>
                  </g>
                </g>
                """)
            elif skin_id == "yukino-uniform":
                # Delicate pixel snowflakes ("雪之下") drifting gracefully above her straight dark hair.
                _replace_children_svg(hat, """
                <g class="hat-tilt">
                  <g class="hat-crown-magic">
                    <g class="hat-stars-magic">
                      <rect x="7.1" y="-0.3" width="0.8" height="2.4" fill="#C4E2F3"/>
                      <rect x="6.3" y="0.5" width="2.4" height="0.8" fill="#C4E2F3"/>
                      <rect x="7.2" y="0.6" width="0.6" height="0.6" fill="#F3F2F4"/>
                      <rect x="3.5" y="1.0" width="0.6" height="1.6" fill="#A2BAC8"/>
                      <rect x="3.0" y="1.5" width="1.6" height="0.6" fill="#A2BAC8"/>
                      <rect x="10.9" y="0.8" width="0.6" height="1.6" fill="#F3F2F4"/>
                      <rect x="10.4" y="1.3" width="1.6" height="0.6" fill="#F3F2F4"/>
                    </g>
                  </g>
                </g>
                """)
            else:
                # Yui: warm sunny peach-gold stars & little pink heart clearing her left bun!
                _replace_children_svg(hat, """
                <g class="hat-tilt">
                  <g class="hat-crown-magic">
                    <g class="hat-stars-magic">
                      <rect x="8.2" y="0.2" width="0.8" height="2.2" fill="#F0C5BB"/>
                      <rect x="7.5" y="0.9" width="2.2" height="0.8" fill="#F0C5BB"/>
                      <rect x="8.3" y="1.0" width="0.6" height="0.6" fill="#F3F1EE"/>
                      <rect x="5.2" y="1.2" width="0.7" height="0.7" fill="#AD5B59"/>
                      <rect x="11.2" y="1.4" width="0.7" height="1.5" fill="#F3F1EE"/>
                      <rect x="10.8" y="1.8" width="1.5" height="0.7" fill="#F3F1EE"/>
                    </g>
                  </g>
                </g>
                """)

        sparkles = svg.find(".//{*}g[@id='magic-sparkles']")
        if sparkles is not None:
            if skin_id == "iroha-uniform":
                _recolor_tree(sparkles, {"#FFF3A8": "#E9C1C4", "#DCC5FF": "#F1E8DF"})
            elif skin_id == "yukino-uniform":
                _recolor_tree(sparkles, {"#FFF3A8": "#C4E2F3", "#DCC5FF": "#A2BAC8"})
            else:
                _recolor_tree(sparkles, {"#FFF3A8": "#F0C5BB", "#DCC5FF": "#F3F1EE"})

    elif name == "clawd-working-carrying.svg":
        # Remove delivery cap completely so their hairstyles stay pure and unobstructed.
        cap = svg.find(".//{*}g[@class='cap-sway']")
        if cap is not None:
            cap[:] = []

        # Restyle the backpack to each girl's Sobu High school bag.
        if skin_id == "iroha-uniform":
            _recolor_tree(svg, {"#5C9CE6": "#A97962", "#3D7AC7": "#714E54", "#2D5FA5": "#5A4643", "#FFD54F": "#E4B6B8"})
        elif skin_id == "yukino-uniform":
            _recolor_tree(svg, {"#5C9CE6": "#4B4B4B", "#3D7AC7": "#2D3035", "#2D5FA5": "#2A2A2C", "#FFD54F": "#A75150"})
        else:
            _recolor_tree(svg, {"#5C9CE6": "#F0C5BB", "#3D7AC7": "#D48C8B", "#2D5FA5": "#78464C", "#FFD54F": "#F3F1EE"})

    elif name in ("clawd-coffee-hand.svg", "clawd-coffee-head-flip.svg"):
        if skin_id == "iroha-uniform":
            _recolor_tree(svg, {"#F4F4F6": "#F1E8DF", "#D7D7DC": "#E9C1C4", "#AFAFB8": "#9D6B70", "#D97757": "#AB5C5C"})
        elif skin_id == "yukino-uniform":
            _recolor_tree(svg, {"#F4F4F6": "#F3F2F4", "#D7D7DC": "#D9D4D2", "#AFAFB8": "#6A7C8A", "#D97757": "#A75150"})
        else:
            _recolor_tree(svg, {"#F4F4F6": "#F3F1EE", "#D7D7DC": "#F0C5BB", "#AFAFB8": "#A86168", "#D97757": "#AD5B59"})

    elif name == "clawd-headphones-groove.svg":
        note = svg.find(".//{*}g[@id='music-note']")
        if note is not None:
            note.set("fill", "#E4B6B8" if skin_id == "iroha-uniform" else "#A2BAC8" if skin_id == "yukino-uniform" else "#F0C5BB")

    elif name == "clawd-about-hero.svg":
        glasses = svg.find(".//{*}g[@class='glasses-fly']")
        if glasses is not None:
            frame_col = "#714E54" if skin_id == "iroha-uniform" else "#2D3035" if skin_id == "yukino-uniform" else "#78464C"
            _recolor_tree(glasses, {"#000000": frame_col})


def _apply_desktop_pose_polish(svg, name, costume, defs_set, style):
    palette = costume.settings
    clearance = float(palette.get("crownClearance", 2.1))

    if name == "clawd-static-base.svg":
        svg.set("viewBox", "-1 0 17 16")
    elif name == "clawd-about-hero.svg":
        svg.set("viewBox", "-2 1.2 20 16.8")
    elif name in ("clawd-idle-yawn.svg", "clawd-idle-living.svg"):
        mouth = svg.find(".//{*}rect[@class='yawn-mouth']")
        if mouth is not None:
            mouth.attrib.update(x="6.6", y="9.1", width="1.8", height="0.9")
            style.text += """
.yawn-mouth{transform-origin:7.5px 9.55px}
@keyframes arm-l-yawn{0%,12%{transform:translate(0,0) rotate(0deg)}38%{transform:translate(-0.4px,-1px) rotate(42deg)}50%{transform:translate(-0.7px,-1.5px) rotate(72deg)}78%,100%{transform:translate(0,1px) rotate(-15deg)}}
@keyframes arm-r-yawn{0%,12%{transform:translate(0,0) rotate(0deg)}38%{transform:translate(0.4px,-1px) rotate(-42deg)}50%{transform:translate(0.7px,-1.5px) rotate(-72deg)}78%,100%{transform:translate(0,1px) rotate(15deg)}}
"""
    elif name == "clawd-react-left.svg":
        # Anchor the reacting arm at the shoulder instead of SVG (0,0) so the
        # sleeved arm lifts crisply beside the torso instead of detaching.
        style.text += """
.arm-l-react{transform-origin:2px 10px}
@keyframes arm-l-return{0%,8%{transform:none}16%,56%{transform:translate(-0.4px,-1.1px) rotate(20deg)}84%,100%{transform:none}}
"""
    elif name == "clawd-react-right.svg":
        style.text += """
.arm-r-react{transform-origin:13px 10px}
@keyframes arm-r-return{0%,8%{transform:none}16%,56%{transform:translate(0.4px,-1.1px) rotate(-20deg)}84%,100%{transform:none}}
"""
    elif name == "clawd-coffee-head-flip.svg":
        shift = round(clearance - 0.15, 2)
        shadow = svg.find(".//{*}rect[@id='coffee-cup-shadow']")
        if shadow is not None:
            shadow.set("y", f"{6.0 - shift:.2f}")
        flight = svg.find(".//{*}g[@class='cup-flight']")
        if flight is not None and len(flight) > 0:
            inner = flight[0]
            inner.set("transform", f"translate(4.4 {2.0 - shift:.2f}) scale(0.55)")
    elif name == "clawd-coffee-hand.svg":
        dots = svg.find(".//{*}g[@id='speechless-dots']")
        if dots is not None:
            _prepend_transform(dots, f"translate(0 {-round(clearance - 0.1, 2)})")
    elif name == "clawd-working-typing.svg":
        screen = svg.find(".//{*}g[@id='screen']")
        if screen is not None:
            screen.set("transform", "translate(1.25, -1.8)")
    elif name == "clawd-working-ultrathink.svg":
        shift_y = f"translate(0 {-round(clearance - 0.1, 2)})"
        for child in list(svg):
            if child in defs_set:
                continue
            local = _local(child)
            if local == "text" or (local == "g" and child.get("fill") in ("#FFD700", "#AAAAAA", "#FF6B35")):
                _prepend_transform(child, shift_y)
    elif name == "clawd-idle-low-battery.svg":
        battery = svg.find(".//{*}g[@id='battery']")
        if battery is not None:
            y = round(2.2 - clearance + 0.35, 2)
            battery.set("transform", battery.get("transform", "").replace("translate(8 2.2)", f"translate(8 {y})"))
    elif name == "clawd-idle-reading.svg":
        fx = svg.find(".//{*}g[@class='reading-fx']")
        if fx is not None:
            _prepend_transform(fx, "translate(0 -1.8)")
    elif name == "clawd-headphones-groove.svg":
        band_col = costume._material_color(palette.get("grooveHeadband", palette["blazer"]))
        cup_outer = costume._material_color(palette.get("grooveCupOuter", palette["blazer"]))
        cup_mid = costume._material_color(palette.get("grooveCupMid", palette["accent"]))
        cup_inner = costume._material_color(palette.get("grooveCupInner", palette["cuff"]))
        band = svg.find(".//{*}g[@fill='#1D5C83']")
        if band is not None:
            band.set("fill", band_col)
            _prepend_transform(band, f"translate(0 {-round(clearance - 1.15, 2)})")
            # Extend side stems smoothly down into the earcup housing so the raised
            # arch stays joined even during peak beat-sync squeeze.
            ET.SubElement(band, tag("rect"), x="1.35", y="5.55", width="0.75", height="2.1")
            ET.SubElement(band, tag("rect"), x="12.9", y="5.5", width="0.75", height="2.1")
        for cls in ("earcup-left", "earcup-right"):
            cup = svg.find(f".//{{*}}g[@class='{cls}']")
            if cup is not None:
                rects = list(cup)
                if len(rects) >= 3:
                    rects[0].set("fill", cup_outer)
                    rects[1].set("fill", cup_mid)
                    rects[2].set("fill", cup_inner)
    elif name == "clawd-working-wizard.svg":
        _apply_character_props(svg, name, costume, defs_set)
    elif name == "clawd-working-building.svg":
        _apply_character_props(svg, name, costume, defs_set)
    elif name == "clawd-outlaw-bender.svg":
        _apply_character_props(svg, name, costume, defs_set)
    elif name == "clawd-working-carrying.svg":
        _apply_character_props(svg, name, costume, defs_set)
    elif name == "clawd-working-typing-boss.svg":
        _apply_character_props(svg, name, costume, defs_set)
    if name in ("clawd-coffee-hand.svg", "clawd-coffee-head-flip.svg", "clawd-headphones-groove.svg", "clawd-about-hero.svg"):
        _apply_character_props(svg, name, costume, defs_set)


def draw_desktop(src, costume):
    svg = ET.parse(src).getroot()
    name = src.name
    palette = costume.settings
    svg.set("data-skin", palette["id"])
    style = _ensure_style(svg)
    style.text += DESKTOP_SKIN_CSS

    defs_set = _build_defs_set(svg)
    torso, torso_kind = _find_rendered_torso(svg, defs_set)
    parents = _parent_map(svg)
    mirror = _has_horizontal_flip(torso, parents)

    _move_trailing_legs_before_torso(svg, torso, parents, name)
    parents = _parent_map(svg)
    parent = parents[torso]

    mode = "hat" if name in DESKTOP_HAT_POSES else ("sploot" if torso_kind == "sploot" else "standard")
    bob = costume.desktop_hair("bob", mode=mode, mirror=mirror)
    uniform = costume.piece("uniform", mirror=mirror)
    locks = costume.desktop_hair("locks", mode=mode, mirror=mirror)

    if torso_kind == "sploot":
        # Exact affine fit from standing torso (2,6,11x7) to sploot torso (1,10,13x5).
        sploot = ET.Element(tag("g"), {
            "class": "skin-sploot",
            "transform": "translate(1 10) scale(1.181818 0.714286) translate(-2 -6)",
        })
        sploot.append(bob)
        sploot.append(uniform)
        sploot.append(locks)
        idx = list(parent).index(torso) + 1
        parent.insert(idx, sploot)
    elif name == "clawd-collapse-sleep.svg":
        # Wrap the animated torso rect and costume in one .rest-torso group so
        # the hair and uniform squash cleanly from standing into the sploot pose.
        idx = list(parent).index(torso)
        cls = torso.attrib.pop("class", "rest-torso")
        wrapper = ET.Element(tag("g"), {"class": cls})
        parent.remove(torso)
        parent.insert(idx, wrapper)
        wrapper.append(torso)
        wrapper.append(bob)
        wrapper.append(uniform)
        wrapper.append(locks)
    elif name == "clawd-wake.svg":
        # #accessory-anchor holds torso-shift; animate the costume around the
        # exact same (2px, 6px) pivot as the torso's scale-top-left keyframe.
        wake_skin = ET.Element(tag("g"), {"class": "once skin-wake-shape"})
        wake_skin.append(bob)
        wake_skin.append(uniform)
        wake_skin.append(locks)
        parent.append(wake_skin)
        style.text += "\n.skin-wake-shape{transform-origin:2px 6px;animation:torso-shape 1.5s linear forwards}\n"
    else:
        idx = list(parent).index(torso) + 1
        parent.insert(idx, bob)
        parent.insert(idx + 1, uniform)

    _decorate_desktop_arms(svg, costume, defs_set, name)

    if torso_kind != "sploot" and name not in ("clawd-collapse-sleep.svg", "clawd-wake.svg"):
        parents = _parent_map(svg)
        parent = parents[uniform]
        after_uniform = list(parent).index(uniform) + 1
        locks_idx = _find_locks_index(parent, after_uniform, name)
        parent.insert(locks_idx, locks)

    _apply_desktop_pose_polish(svg, name, costume, defs_set, style)
    ET.indent(svg, space="  ")
    return ET.tostring(svg, encoding="unicode") + "\n"


def export(folder):
    costume = Costume(folder)
    assets = folder / "assets"
    assets.mkdir(exist_ok=True)
    preview = {}
    # Resolve from the same locked family manifests used for the bundled art.
    for family in ["CALL", "SCREEN", "SIDE", "MUSIC"]:
        for filename in json.loads((ORIGINAL / f"{family}-ASSETS.json").read_text())["files"]:
            artwork = draw(ORIGINAL / filename, costume)
            (assets / filename).write_text(artwork)
            preview[filename] = artwork
    preview["clawd-side-phone.svg"] = compact_phone(preview)
    (assets / "clawd-side-phone.svg").write_text(preview["clawd-side-phone.svg"])

    # Export all 50 desktop pet animations from UPSTREAM.json onto the same uniform rig.
    desktop_preview = {}
    desktop_files = sorted(json.loads((ORIGINAL / "UPSTREAM.json").read_text())["assets"].keys())
    for filename in desktop_files:
        artwork = draw_desktop(ORIGINAL / filename, costume)
        (assets / filename).write_text(artwork)
        desktop_preview[filename] = artwork

    for face in sorted(ORIGINAL.glob("clawd-call-face-*.svg")):
        preview[face.name] = face.read_text()
    performance = (ORIGINAL / "call-performance.js").read_text()
    (assets / "preview-art.js").write_text(
        "// Generated by build.py. Embedded for offline file:// viewing.\n"
        + "window.clawdSkins ||= {};\n"
        + f"window.clawdSkins[{json.dumps(folder.name)}] = " + json.dumps(preview, ensure_ascii=False, indent=2) + ";\n"
        + "window.performClawdFace = (\n" + performance + ");\n"
    )
    (assets / "desktop-preview-art.js").write_text(
        "// Generated by build.py. Desktop pet artwork embedded for offline file:// viewing.\n"
        + "window.clawdDesktopSkins ||= {};\n"
        + f"window.clawdDesktopSkins[{json.dumps(folder.name)}] = " + json.dumps(desktop_preview, ensure_ascii=False, indent=2) + ";\n"
    )

    page = (HERE / "preview.html").read_text().replace(
        '<html lang="zh-CN">', f'<html lang="zh-CN" data-pack="{folder.name}">'
    )
    (folder / "preview.html").write_text(page)
    print(f"{costume.settings['title']} — {folder.relative_to(HERE)}/assets (24 call/island + {len(desktop_files)} desktop)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folders", nargs="*", help="Skin folder names (default: export all skins)")
    args = parser.parse_args()
    folders = [HERE / name for name in args.folders] or sorted(p.parent for p in HERE.glob("*/skin.json"))
    for folder in folders:
        export(folder)
