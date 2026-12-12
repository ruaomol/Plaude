/* Coopanion 04ce022 / AGPL-3.0-or-later. See UPSTREAM-LICENSE and Source/. Native JavaScriptCore adapter. */
var ClawdPhonemes = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __defNormalProp = (obj, key, value) => key in obj ? __defProp(obj, key, { enumerable: true, configurable: true, writable: true, value }) : obj[key] = value;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);
  var __publicField = (obj, key, value) => __defNormalProp(obj, typeof key !== "symbol" ? key + "" : key, value);

  // <stdin>
  var stdin_exports = {};
  __export(stdin_exports, {
    units: () => units
  });

  // native-data:node:fs
  function readFileSync(path) {
    return globalThis.clawdReadSpeechData(path);
  }

  // native-data:node:zlib
  function gunzipSync(value) {
    return value;
  }

  // native-data:node:path
  function join(...parts) {
    return parts.join("/");
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/ipa.ts
  var TILDE = "\u0303";
  var MARKS = /[ːˑʰ͈̞̝̹̜̩̯͜͡‍]/g;
  var CONSONANTS = {
    p: { c: "p" },
    b: { c: "b" },
    t: { c: "t" },
    d: { c: "d" },
    k: { c: "k" },
    \u0261: { c: "g" },
    g: { c: "g" },
    q: { c: "k" },
    \u0294: { c: "" },
    f: { c: "f" },
    \u0278: { c: "f" },
    v: { c: "w" },
    \u03B2: { c: "w" },
    \u028B: { c: "w" },
    \u03B8: { c: "s" },
    \u00F0: { c: "d" },
    s: { c: "s" },
    z: { c: "z" },
    \u0283: { c: "sh" },
    \u0282: { c: "sh" },
    \u0292: { c: "r" },
    \u0290: { c: "r" },
    \u0255: { c: "x" },
    \u0291: { c: "x" },
    \u00E7: { c: "x" },
    x: { c: "h" },
    \u03C7: { c: "h" },
    h: { c: "h" },
    \u0266: { c: "h" },
    \u0281: { c: "h" },
    \u0280: { c: "l" },
    m: { c: "m" },
    n: { c: "n" },
    \u014B: { c: "n" },
    l: { c: "l" },
    \u026B: { c: "l" },
    \u026D: { c: "l" },
    r: { c: "l" },
    \u027E: { c: "l" },
    \u0279: { c: "r" },
    t\u0283: { c: "ch" },
    d\u0292: { c: "zh" },
    ts: { c: "c" },
    dz: { c: "z" },
    t\u0255: { c: "q" },
    d\u0291: { c: "j" },
    pf: { c: "f" },
    \u0272: { c: "n", glide: "i" },
    \u028E: { c: "l", glide: "i" }
  };
  var GLIDES = { j: "i", \u029D: "i", \u0265: "i", \u02B2: "i", w: "u", \u0270: "u" };
  var LIQUIDS = /* @__PURE__ */ new Set(["l", "r", "h"]);
  var NASAL_CODA = { n: "n", m: "n", \u014B: "ng", \u0274: "ng", N: "n" };
  var VOWELS = [
    ["a\u026A", "ai"],
    ["ai", "ai"],
    ["\xE4i", "ai"],
    ["\u0251\u026A", "ai"],
    ["aj", "ai"],
    ["a\u028A", "ao"],
    ["au", "ao"],
    ["\u0251\u028A", "ao"],
    ["e\u026A", "ei"],
    ["ei", "ei"],
    ["\u025B\u026A", "ei"],
    ["o\u028A", "ou"],
    ["\u0259\u028A", "ou"],
    ["ou", "ou"],
    ["\u0254\u026A", "ou"],
    ["\u0254\u028F", "ou"],
    ["oi", "ou"],
    ["a", "a"],
    ["\xE4", "a"],
    ["\u0250", "a"],
    ["\u0251", "a"],
    ["\xE6", "a"],
    ["\u0252", "a"],
    ["e", "ei"],
    ["\u025B", "ei"],
    ["\u0259", "e"],
    ["\u028C", "e"],
    ["\u025C", "e"],
    ["\u025D", "e"],
    ["\u025A", "e"],
    ["\u0258", "e"],
    ["\u0264", "e"],
    ["\xF8", "e"],
    ["\u0153", "e"],
    ["\u0275", "e"],
    ["i", "i"],
    ["\u026A", "i"],
    ["\u0268", "i"],
    ["o", "o"],
    ["\u0254", "o"],
    ["u", "u"],
    ["\u028A", "u"],
    ["\u026F", "u"],
    ["\u0289", "u"],
    ["y", "v"],
    ["\u028F", "v"]
  ];
  var VOWEL_CHARS = new Set("a\xE4\u0250\u0251\xE6\u0252e\u025B\u0259\u028C\u025C\u025D\u025A\u0258\u0264\xF8\u0153\u0275i\u026A\u0268o\u0254u\u028A\u026F\u0289y\u028F");
  var NASAL_VOWEL = {
    \u025B: ["a", "n"],
    \u0153: ["a", "n"],
    e: ["ei", "n"],
    i: ["i", "n"],
    u: ["u", "n"],
    \u0251: ["a", "ng"],
    a: ["a", "ng"],
    \u0250: ["a", "ng"],
    \u0254: ["o", "ng"],
    o: ["o", "ng"]
  };
  var bareOf = (p) => p.normalize("NFD").replace(MARKS, "");
  var isVowel = (p) => VOWEL_CHARS.has(bareOf(p)[0] ?? "");
  function vowel(p) {
    const bare2 = bareOf(p);
    if (bare2.includes(TILDE)) {
      const base = bare2.replace(TILDE, "")[0] ?? "a";
      return NASAL_VOWEL[base] ?? ["a", "ng"];
    }
    for (const [v, n] of VOWELS) if (bare2.startsWith(v)) return [n, ""];
    return ["e", ""];
  }
  function ipaSyllables(phs) {
    const out = [];
    let onset = null, glide = null, stress = false;
    const after = (i) => {
      let j = i + 1;
      while (phs[j] && (phs[j].p === "\u02C8" || phs[j].p === "\u02CC")) j++;
      return j;
    };
    for (let i = 0; i < phs.length; i++) {
      const { p, at } = phs[i];
      if (p === "\u02C8") {
        stress = true;
        continue;
      }
      if (p === "\u02CC") continue;
      if (isVowel(p)) {
        let [nucleus, coda] = vowel(p);
        const n = after(i), next = phs[n] && bareOf(phs[n].p), beyond = phs[after(n)];
        if (!coda && next && NASAL_CODA[next] && !(beyond && isVowel(beyond.p))) {
          coda = NASAL_CODA[next];
          i = n;
        }
        out.push({ at: onset?.at ?? glide?.at ?? at, initial: onset?.c ?? "", glide: glide?.g ?? "", nucleus, coda, stress });
        onset = null;
        glide = null;
        stress = false;
        continue;
      }
      const bare2 = bareOf(p);
      if (GLIDES[bare2] && (bare2 === "\u02B2" || phs[after(i)] && isVowel(phs[after(i)].p))) {
        glide = { g: GLIDES[bare2], at: onset?.at ?? at };
        continue;
      }
      const c = CONSONANTS[bare2] ?? CONSONANTS[bare2[0] ?? ""];
      if (!c) continue;
      if (onset && onset.c && LIQUIDS.has(c.c) && !LIQUIDS.has(onset.c)) continue;
      onset = { c: c.c, at };
      glide = c.glide ? { g: c.glide, at } : null;
    }
    return out;
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/japanese.ts
  var ROWS = [
    ["\u3042\u3044\u3046\u3048\u304A", ["a", "i", "\u026F", "e", "o"]],
    ["\u304B\u304D\u304F\u3051\u3053", ["k a", "k i", "k \u026F", "k e", "k o"]],
    ["\u304C\u304E\u3050\u3052\u3054", ["\u0261 a", "\u0261 i", "\u0261 \u026F", "\u0261 e", "\u0261 o"]],
    ["\u3055\u3057\u3059\u305B\u305D", ["s a", "\u0255 i", "s \u026F", "s e", "s o"]],
    ["\u3056\u3058\u305A\u305C\u305E", ["z a", "d\u0291 i", "z \u026F", "z e", "z o"]],
    ["\u305F\u3061\u3064\u3066\u3068", ["t a", "t\u0255 i", "ts \u026F", "t e", "t o"]],
    ["\u3060\u3062\u3065\u3067\u3069", ["d a", "d\u0291 i", "z \u026F", "d e", "d o"]],
    ["\u306A\u306B\u306C\u306D\u306E", ["n a", "\u0272 i", "n \u026F", "n e", "n o"]],
    ["\u306F\u3072\u3075\u3078\u307B", ["h a", "\xE7 i", "\u0278 \u026F", "h e", "h o"]],
    ["\u3070\u3073\u3076\u3079\u307C", ["b a", "b i", "b \u026F", "b e", "b o"]],
    ["\u3071\u3074\u3077\u307A\u307D", ["p a", "p i", "p \u026F", "p e", "p o"]],
    ["\u307E\u307F\u3080\u3081\u3082", ["m a", "m i", "m \u026F", "m e", "m o"]],
    ["\u3089\u308A\u308B\u308C\u308D", ["\u027E a", "\u027E i", "\u027E \u026F", "\u027E e", "\u027E o"]],
    ["\u3084\u3086\u3088", ["j a", "j \u026F", "j o"]],
    ["\u308F\u3090\u3091\u3092", ["w a", "i", "e", "o"]],
    ["\u3094", ["v \u026F"]],
    ["\u3093", ["N"]]
  ];
  var MORA = /* @__PURE__ */ new Map();
  for (const [kana, ps] of ROWS) [...kana].forEach((k, i) => MORA.set(k, ps[i].split(" ")));
  var SMALL_Y = { "\u3083": "a", "\u3085": "\u026F", "\u3087": "o" };
  var SMALL_V = { "\u3041": "a", "\u3043": "i", "\u3045": "\u026F", "\u3047": "e", "\u3049": "o" };
  var PALATAL = /* @__PURE__ */ new Set(["\u0255", "d\u0291", "t\u0255", "\xE7", "\u0272"]);
  var hira = (ch) => {
    const cp = ch.codePointAt(0);
    return cp >= 12449 && cp <= 12534 ? String.fromCodePoint(cp - 96) : ch;
  };
  var isKana = (ch) => /[ぁ-ゖァ-ヺー]/.test(ch);
  var isKanji = (ch) => /[㐀-䶿一-鿿々]/.test(ch);
  function kanaPhonemes(kana) {
    const out = [];
    let lastVowel = -1;
    for (const [raw, at] of kana) {
      const k = hira(raw);
      if (k === "\u3063") continue;
      if (k === "\u30FC") {
        const v = lastVowel >= 0 ? out[lastVowel].p : "";
        if (v === "o" || v === "e") out[lastVowel].p = v === "o" ? "ou" : "ei";
        continue;
      }
      if (SMALL_Y[k] && lastVowel >= 0) {
        const v = out[lastVowel];
        const cons = out[lastVowel - 1];
        v.p = SMALL_Y[k];
        if (cons && !PALATAL.has(cons.p)) {
          out.splice(lastVowel, 0, { p: "j", at: cons.at });
          lastVowel++;
        }
        continue;
      }
      if (SMALL_V[k] && lastVowel >= 0) {
        out[lastVowel].p = SMALL_V[k];
        continue;
      }
      const prev = lastVowel >= 0 ? out[lastVowel].p : "";
      if (k === "\u3046" && (prev === "o" || prev === "\u026F") || k === "\u3044" && prev === "e") {
        out[lastVowel].p = prev === "o" ? "ou" : prev === "e" ? "ei" : "\u026F\u02D0";
        continue;
      }
      const m = MORA.get(k);
      if (!m) continue;
      for (const p of m) out.push({ p, at });
      lastVowel = m.at(-1) === "N" ? -1 : out.length - 1;
    }
    return out;
  }
  function ownReading(run, i, r) {
    const inWord = i > 0 && isKanji(run[i - 1]) || i + 1 < run.length && isKanji(run[i + 1]);
    if (inWord && r.on[0]) return r.on[0];
    const tail = run.slice(i + 1).match(/^[ぁ-ゟ]+/)?.[0] ?? "";
    for (const k of r.kun) for (let cut = 1; cut < k.length; cut++) if (tail.startsWith(k.slice(cut))) return k.slice(0, cut);
    return r.kun[0] ?? r.on[0];
  }
  function japanesePhonemes(run, start, readings) {
    const kana = [];
    const spread = (reading, i2, len) => {
      const chars = [...reading];
      chars.forEach((k, n) => kana.push([k, start + i2 + Math.floor(n * len / chars.length)]));
    };
    let i = 0;
    while (i < run.length) {
      if (!isKanji(run[i])) {
        kana.push([run[i], start + i]);
        i++;
        continue;
      }
      let len = Math.min(readings.longest, run.length - i), reading;
      for (; len > 0; len--) {
        reading = readings.word(run.slice(i, i + len));
        if (reading) break;
      }
      if (reading) {
        spread(reading, i, len);
        i += len;
        continue;
      }
      const own = readings.kanji(run[i] === "\u3005" && i > 0 ? run[i - 1] : run[i]);
      const said = own && ownReading(run, i, own);
      if (said) spread(said, i, 1);
      i++;
    }
    return kanaPhonemes(kana);
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/jukujikun.ts
  var JUKUJIKUN = {
    \u660E\u65E5: "\u3042\u3059",
    \u5C0F\u8C46: "\u3042\u305A\u304D",
    \u6D77\u5973: "\u3042\u307E",
    \u6D77\u58EB: "\u3042\u307E",
    \u786B\u9EC4: "\u3044\u304A\u3046",
    \u610F\u6C17\u5730: "\u3044\u304F\u3058",
    \u7530\u820E: "\u3044\u306A\u304B",
    \u606F\u5439: "\u3044\u3076\u304D",
    \u6D77\u539F: "\u3046\u306A\u3070\u3089",
    \u4E73\u6BCD: "\u3046\u3070",
    \u6D6E\u6C17: "\u3046\u308F\u304D",
    \u6D6E\u3064\u304F: "\u3046\u308F\u3064\u304F",
    \u7B11\u9854: "\u3048\u304C\u304A",
    \u53D4\u7236: "\u304A\u3058",
    \u4F2F\u7236: "\u304A\u3058",
    \u5927\u4EBA: "\u304A\u3068\u306A",
    \u4E59\u5973: "\u304A\u3068\u3081",
    \u53D4\u6BCD: "\u304A\u3070",
    \u4F2F\u6BCD: "\u304A\u3070",
    \u304A\u5DE1\u308A\u3055\u3093: "\u304A\u307E\u308F\u308A\u3055\u3093",
    \u304A\u795E\u9152: "\u304A\u307F\u304D",
    \u6BCD\u5C4B: "\u304A\u3082\u3084",
    \u6BCD\u5BB6: "\u304A\u3082\u3084",
    \u6BCD\u3055\u3093: "\u304B\u3042\u3055\u3093",
    \u795E\u697D: "\u304B\u3050\u3089",
    \u6CB3\u5CB8: "\u304B\u3057",
    \u935B\u51B6: "\u304B\u3058",
    \u98A8\u90AA: "\u304B\u305C",
    \u56FA\u553E: "\u304B\u305F\u305A",
    \u4EEE\u540D: "\u304B\u306A",
    \u868A\u5E33: "\u304B\u3084",
    \u70BA\u66FF: "\u304B\u308F\u305B",
    \u6CB3\u539F: "\u304B\u308F\u3089",
    \u5DDD\u539F: "\u304B\u308F\u3089",
    \u6628\u65E5: "\u304D\u306E\u3046",
    \u4ECA\u65E5: "\u304D\u3087\u3046",
    \u679C\u7269: "\u304F\u3060\u3082\u306E",
    \u7384\u4EBA: "\u304F\u308D\u3046\u3068",
    \u4ECA\u671D: "\u3051\u3055",
    \u666F\u8272: "\u3051\u3057\u304D",
    \u5FC3\u5730: "\u3053\u3053\u3061",
    \u5C45\u58EB: "\u3053\u3058",
    \u4ECA\u5E74: "\u3053\u3068\u3057",
    \u65E9\u4E59\u5973: "\u3055\u304A\u3068\u3081",
    \u96D1\u9B5A: "\u3056\u3053",
    \u685F\u6577: "\u3055\u3058\u304D",
    \u5DEE\u3057\u652F\u3048\u308B: "\u3055\u3057\u3064\u304B\u3048\u308B",
    \u4E94\u6708: "\u3055\u3064\u304D",
    \u65E9\u82D7: "\u3055\u306A\u3048",
    \u4E94\u6708\u96E8: "\u3055\u307F\u3060\u308C",
    \u6642\u96E8: "\u3057\u3050\u308C",
    \u5C3B\u5C3E: "\u3057\u3063\u307D",
    \u7AF9\u5200: "\u3057\u306A\u3044",
    \u8001\u8217: "\u3057\u306B\u305B",
    \u829D\u751F: "\u3057\u3070\u3075",
    \u6E05\u6C34: "\u3057\u307F\u305A",
    \u4E09\u5473\u7DDA: "\u3057\u3083\u307F\u305B\u3093",
    \u7802\u5229: "\u3058\u3083\u308A",
    \u6570\u73E0: "\u3058\u3085\u305A",
    \u4E0A\u624B: "\u3058\u3087\u3046\u305A",
    \u767D\u9AEA: "\u3057\u3089\u304C",
    \u7D20\u4EBA: "\u3057\u308D\u3046\u3068",
    \u5E2B\u8D70: "\u3057\u308F\u3059",
    \u6570\u5BC4\u5C4B: "\u3059\u304D\u3084",
    \u6570\u5947\u5C4B: "\u3059\u304D\u3084",
    \u76F8\u64B2: "\u3059\u3082\u3046",
    \u8349\u5C65: "\u305E\u3046\u308A",
    \u5C71\u8ECA: "\u3060\u3057",
    \u592A\u5200: "\u305F\u3061",
    \u7ACB\u3061\u9000\u304F: "\u305F\u3061\u306E\u304F",
    \u4E03\u5915: "\u305F\u306A\u3070\u305F",
    \u8DB3\u888B: "\u305F\u3073",
    \u7A1A\u5150: "\u3061\u3054",
    \u4E00\u65E5: "\u3064\u3044\u305F\u3061",
    \u7BC9\u5C71: "\u3064\u304D\u3084\u307E",
    \u6885\u96E8: "\u3064\u3086",
    \u51F8\u51F9: "\u3067\u3053\u307C\u3053",
    \u624B\u4F1D\u3046: "\u3066\u3064\u3060\u3046",
    \u4F1D\u99AC\u8239: "\u3066\u3093\u307E\u305B\u3093",
    \u6295\u7DB2: "\u3068\u3042\u307F",
    \u7236\u3055\u3093: "\u3068\u3046\u3055\u3093",
    \u5341\u91CD\u4E8C\u5341\u91CD: "\u3068\u3048\u306F\u305F\u3048",
    \u8AAD\u7D4C: "\u3069\u304D\u3087\u3046",
    \u6642\u8A08: "\u3068\u3051\u3044",
    \u53CB\u9054: "\u3068\u3082\u3060\u3061",
    \u4EF2\u4EBA: "\u306A\u3053\u3046\u3069",
    \u540D\u6B8B: "\u306A\u3054\u308A",
    \u96EA\u5D29: "\u306A\u3060\u308C",
    \u5144\u3055\u3093: "\u306B\u3044\u3055\u3093",
    \u59C9\u3055\u3093: "\u306D\u3048\u3055\u3093",
    \u91CE\u826F: "\u306E\u3089",
    \u795D\u8A5E: "\u306E\u308A\u3068",
    \u535A\u58EB: "\u306F\u304B\u305B",
    \u4E8C\u5341\u6B73: "\u306F\u305F\u3061",
    \u4E8C\u5341\u65E5: "\u306F\u3064\u304B",
    \u6CE2\u6B62\u5834: "\u306F\u3068\u3070",
    \u4E00\u4EBA: "\u3072\u3068\u308A",
    \u65E5\u548C: "\u3072\u3088\u308A",
    \u4E8C\u4EBA: "\u3075\u305F\u308A",
    \u4E8C\u65E5: "\u3075\u3064\u304B",
    \u5439\u96EA: "\u3075\u3076\u304D",
    \u4E0B\u624B: "\u3078\u305F",
    \u90E8\u5C4B: "\u3078\u3084",
    \u8FF7\u5B50: "\u307E\u3044\u3054",
    \u771F\u9762\u76EE: "\u307E\u3058\u3081",
    \u771F\u3063\u8D64: "\u307E\u3063\u304B",
    \u771F\u3063\u9752: "\u307E\u3063\u3055\u304A",
    \u571F\u7523: "\u307F\u3084\u3052",
    \u606F\u5B50: "\u3080\u3059\u3053",
    \u773C\u93E1: "\u3081\u304C\u306D",
    \u731B\u8005: "\u3082\u3055",
    \u7D05\u8449: "\u3082\u307F\u3058",
    \u6728\u7DBF: "\u3082\u3081\u3093",
    \u6700\u5BC4\u308A: "\u3082\u3088\u308A",
    \u516B\u767E\u9577: "\u3084\u304A\u3061\u3087\u3046",
    \u516B\u767E\u5C4B: "\u3084\u304A\u3084",
    \u5927\u548C: "\u3084\u307E\u3068",
    \u5F25\u751F: "\u3084\u3088\u3044",
    \u6D74\u8863: "\u3086\u304B\u305F",
    \u884C\u65B9: "\u3086\u304F\u3048",
    \u5BC4\u5E2D: "\u3088\u305B",
    \u82E5\u4EBA: "\u308F\u3053\u3046\u3069"
  };

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/korean.ts
  var INITIAL = ["k", "k\u0348", "n", "t", "t\u0348", "\u027E", "m", "p", "p\u0348", "s", "s\u0348", "", "t\u0255", "t\u0255\u0348", "t\u0255\u02B0", "k\u02B0", "t\u02B0", "p\u02B0", "h"];
  var MEDIAL = ["a", "\u025B", "j a", "j \u025B", "\u028C", "e", "j \u028C", "j e", "o", "w a", "w \u025B", "w e", "j o", "u", "w \u028C", "w e", "w i", "j u", "\u026F", "\u0270 i", "i"];
  var FINAL = ["", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "\u014B", "t", "t", "k", "t", "p", "t"];
  var LINKED = ["", "\u0261", "k\u0348", "k s", "n", "n d\u0291", "n", "d", "\u027E", "l \u0261", "l m", "l b", "l s", "l t\u02B0", "l p\u02B0", "\u027E", "m", "b", "p s", "s", "s\u0348", "", "d\u0291", "t\u0255\u02B0", "k\u02B0", "t\u02B0", "p\u02B0", ""];
  var SILENT_INITIAL = 11;
  function hangulPhonemes(run, start) {
    const out = [];
    const blocks = [...run].map((ch) => ch.codePointAt(0) - 44032);
    let carried = "";
    blocks.forEach((s, k) => {
      const at = start + k;
      if (s < 0 || s > 11171) return;
      const ini = Math.floor(s / 588), med = Math.floor(s % 588 / 28), fin = s % 28;
      const onset = carried || INITIAL[ini];
      carried = "";
      for (const p of [onset, ...MEDIAL[med].split(" ")]) if (p) out.push({ p, at });
      const next = blocks[k + 1];
      if (fin && next !== void 0 && Math.floor(next / 588) === SILENT_INITIAL && LINKED[fin]) {
        const parts = LINKED[fin].split(" ");
        carried = parts.pop();
        for (const p of parts) out.push({ p, at });
      } else if (fin) out.push({ p: FINAL[fin], at });
    });
    return out;
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/rules.ts
  var cache = /* @__PURE__ */ new WeakMap();
  function compile(set) {
    let hit = cache.get(set);
    if (hit) return hit;
    const v = escapeClass(set.vowels);
    const ctx = (s, left) => s.replace(/\[[^\]]*\]|./gu, (t) => t === "#" ? left ? "^" : "$" : t === "A" ? `[${v}]` : t === "C" ? `[^${v}\\P{L}]` : t.startsWith("[") ? t : escapeChar(t));
    const byFirst = /* @__PURE__ */ new Map();
    for (const [pattern, phonemes] of set.rules) {
      const m = /^(?:(.*)\))?([^()]+)(?:\((.*))?$/u.exec(pattern);
      if (!m) throw new Error(`bad rule ${pattern}`);
      const [, left = "", group = "", right = ""] = m;
      const re = new RegExp(`${left ? `(?<=${ctx(left, true)})` : ""}${escapeChar(group)}${right ? `(?=${ctx(right, false)})` : ""}`, "uy");
      const first = group[0];
      if (!byFirst.has(first)) byFirst.set(first, []);
      byFirst.get(first).push({ group, re, out: phonemes.split(" ").filter(Boolean) });
    }
    for (const list of byFirst.values()) list.sort((a, b) => b.group.length - a.group.length);
    hit = { byFirst, vowels: new Set(set.vowels) };
    cache.set(set, hit);
    return hit;
  }
  var escapeChar = (s) => s.replace(/[\\^$.*+?()[\]{}|/-]/g, "\\$&");
  var escapeClass = (s) => s.replace(/[\\\]^-]/g, "\\$&");
  function applyRules(word, set) {
    const { byFirst, vowels } = compile(set);
    const out = [];
    let i = 0, prev = "";
    while (i < word.length) {
      const ch = word[i];
      if (ch === prev && !vowels.has(ch) && /\p{L}/u.test(ch)) {
        i++;
        prev = "";
        continue;
      }
      let done = false;
      for (const r of byFirst.get(ch) ?? []) {
        r.re.lastIndex = i;
        if (!r.re.test(word)) continue;
        for (const p of r.out) out.push({ p, at: i });
        prev = r.group.length === 1 ? ch : "";
        i += r.group.length;
        done = true;
        break;
      }
      if (!done) {
        i++;
        prev = "";
      }
    }
    return out;
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/lang.ts
  var EN = {
    vowels: "aeiouy",
    rules: [
      ["tion", "\u0283 \u0259 n"],
      ["sion", "\u0292 \u0259 n"],
      ["ture", "t \u0283 \u0259"],
      ["igh", "a\u026A"],
      ["ough", "\u0254"],
      ["augh", "\u0254"],
      ["eigh", "e\u026A"],
      ["ee", "i"],
      ["ea", "i"],
      ["oo", "u"],
      ["ou", "a\u028A"],
      ["ow", "o\u028A"],
      ["oa", "o\u028A"],
      ["ai", "e\u026A"],
      ["ay", "e\u026A"],
      ["oi", "\u0254\u026A"],
      ["oy", "\u0254\u026A"],
      ["au", "\u0254"],
      ["aw", "\u0254"],
      ["ew", "j u"],
      ["ie(#", "i"],
      ["ch", "t\u0283"],
      ["sh", "\u0283"],
      ["th", "\u03B8"],
      ["ph", "f"],
      ["wh", "w"],
      ["ck", "k"],
      ["ng(#", "\u014B"],
      ["qu", "k w"],
      ["#)kn", "n"],
      ["#)wr", "\u0279"],
      ["c([eiy]", "s"],
      ["c", "k"],
      ["g([eiy]", "d\u0292"],
      ["g", "\u0261"],
      ["x", "k s"],
      ["j", "d\u0292"],
      ["y(A", "j"],
      ["C)y(#", "i"],
      ["y", "\u026A"],
      ["a(Ce#", "e\u026A"],
      ["i(Ce#", "a\u026A"],
      ["o(Ce#", "o\u028A"],
      ["u(Ce#", "j u"],
      ["e(Ce#", "i"],
      ["AC)e(#", ""],
      ["AC)es(#", "z"],
      ["a", "\xE6"],
      ["e", "\u025B"],
      ["i", "\u026A"],
      ["o", "\u0251"],
      ["u", "\u028C"],
      ["b", "b"],
      ["d", "d"],
      ["f", "f"],
      ["h", "h"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["r", "\u0279"],
      ["s", "s"],
      ["t", "t"],
      ["v", "v"],
      ["w", "w"],
      ["z", "z"]
    ]
  };
  var ES = {
    vowels: "aeiou\xE1\xE9\xED\xF3\xFA\xFC",
    rules: [
      ["ch", "t\u0283"],
      ["ll", "\u029D"],
      ["\xF1", "\u0272"],
      ["rr", "r"],
      ["#)r", "r"],
      ["r", "\u027E"],
      ["qu([ei\xE9\xED]", "k"],
      ["gu([ei\xE9\xED]", "\u0261"],
      ["g\xFC", "\u0261 w"],
      ["c([ei\xE9\xED]", "s"],
      ["c", "k"],
      ["z", "s"],
      ["g([ei\xE9\xED]", "x"],
      ["g", "\u0261"],
      ["j", "x"],
      ["h", ""],
      ["v", "b"],
      ["x", "k s"],
      ["y(#", "i"],
      ["y", "\u029D"],
      ["\xE1", "\u02C8 a"],
      ["\xE9", "\u02C8 e"],
      ["\xED", "\u02C8 i"],
      ["\xF3", "\u02C8 o"],
      ["\xFA", "\u02C8 u"],
      ["a", "a"],
      ["e", "e"],
      ["i", "i"],
      ["o", "o"],
      ["u", "u"],
      ["\xFC", "u"],
      ["b", "b"],
      ["d", "d"],
      ["f", "f"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["s", "s"],
      ["t", "t"],
      ["w", "w"]
    ]
  };
  var IT = {
    vowels: "aeiou\xE0\xE8\xE9\xEC\xED\xF2\xF3\xF9\xFA",
    rules: [
      ["ci([aou\xE0\xF2\xF3\xF9]", "t\u0283"],
      ["c([ei\xE8\xE9\xEC]", "t\u0283"],
      ["ch", "k"],
      ["c", "k"],
      ["gi([aou\xE0\xF2\xF3\xF9]", "d\u0292"],
      ["g([ei\xE8\xE9\xEC]", "d\u0292"],
      ["gh", "\u0261"],
      ["gn", "\u0272"],
      ["gli", "\u028E"],
      ["g", "\u0261"],
      ["sci([aou\xE0\xF2\xF3\xF9]", "\u0283"],
      ["sc([ei\xE8\xE9\xEC]", "\u0283"],
      ["qu", "k w"],
      ["z", "ts"],
      ["h", ""],
      ["r", "r"],
      ["j", "j"],
      ["\xE0", "\u02C8 a"],
      ["\xE8", "\u02C8 \u025B"],
      ["\xE9", "\u02C8 e"],
      ["\xEC", "\u02C8 i"],
      ["\xED", "\u02C8 i"],
      ["\xF2", "\u02C8 \u0254"],
      ["\xF3", "\u02C8 o"],
      ["\xF9", "\u02C8 u"],
      ["\xFA", "\u02C8 u"],
      ["a", "a"],
      ["e", "e"],
      ["i", "i"],
      ["o", "o"],
      ["u", "u"],
      ["b", "b"],
      ["d", "d"],
      ["f", "f"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["s", "s"],
      ["t", "t"],
      ["v", "v"],
      ["w", "w"],
      ["x", "k s"],
      ["y", "i"]
    ]
  };
  var PT = {
    vowels: "aeiou\xE1\xE0\xE2\xE3\xE9\xEA\xED\xF3\xF4\xF5\xFA",
    rules: [
      ["lh", "\u028E"],
      ["nh", "\u0272"],
      ["ch", "\u0283"],
      ["\xE3o", "\u0250\u0303"],
      ["\xE3e", "\u0250\u0303"],
      ["\xF5e", "\xF5"],
      ["\xE3", "\u0250\u0303"],
      ["\xF5", "\xF5"],
      ["\xE7", "s"],
      ["c([ei\xE9\xEA\xED]", "s"],
      ["c", "k"],
      ["qu([ei\xE9\xEA\xED]", "k"],
      ["qu", "k w"],
      ["gu([ei\xE9\xEA\xED]", "\u0261"],
      ["g([ei\xE9\xEA\xED]", "\u0292"],
      ["g", "\u0261"],
      ["j", "\u0292"],
      ["#)r", "h"],
      ["rr", "h"],
      ["r(#", "h"],
      ["r", "\u027E"],
      ["A)s(A", "z"],
      ["x", "\u0283"],
      ["h", ""],
      ["l(#", "w"],
      ["d(i", "d\u0292"],
      ["d(es?#", "d\u0292"],
      ["t(i", "t\u0283"],
      ["t(es?#", "t\u0283"],
      ["am(#", "\u0250\u0303"],
      ["an(C", "\u0250\u0303"],
      ["em(#", "\u1EBD"],
      ["en(C", "\u1EBD"],
      ["im(#", "\u0129"],
      ["in(C", "\u0129"],
      ["om(#", "\xF5"],
      ["on(C", "\xF5"],
      ["um(#", "\u0169"],
      ["un(C", "\u0169"],
      ["e(s?#", "i"],
      ["o(s?#", "u"],
      ["\xE1", "\u02C8 a"],
      ["\xE0", "a"],
      ["\xE2", "\u02C8 \u0250"],
      ["\xE9", "\u02C8 \u025B"],
      ["\xEA", "\u02C8 e"],
      ["\xED", "\u02C8 i"],
      ["\xF3", "\u02C8 \u0254"],
      ["\xF4", "\u02C8 o"],
      ["\xFA", "\u02C8 u"],
      ["a", "a"],
      ["e", "e"],
      ["i", "i"],
      ["o", "o"],
      ["u", "u"],
      ["b", "b"],
      ["d", "d"],
      ["f", "f"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["s", "s"],
      ["t", "t"],
      ["v", "v"],
      ["w", "w"],
      ["y", "i"],
      ["z", "z"]
    ]
  };
  var DE = {
    vowels: "aeiou\xE4\xF6\xFCy",
    rules: [
      ["tsch", "t\u0283"],
      ["sch", "\u0283"],
      ["#)sp", "\u0283 p"],
      ["#)st", "\u0283 t"],
      ["chs", "k s"],
      ["[aou])ch", "x"],
      ["au)ch", "x"],
      ["ch", "\xE7"],
      ["ck", "k"],
      ["qu", "k v"],
      ["ph", "f"],
      ["pf", "pf"],
      ["th", "t"],
      ["tz", "ts"],
      ["z", "ts"],
      ["\xDF", "s"],
      ["v", "f"],
      ["w", "v"],
      ["j", "j"],
      ["#)s(A", "z"],
      ["A)s(A", "z"],
      ["ei", "a\u026A"],
      ["ai", "a\u026A"],
      ["ey", "a\u026A"],
      ["ay", "a\u026A"],
      ["ie", "i\u02D0"],
      ["eu", "\u0254\u028F"],
      ["\xE4u", "\u0254\u028F"],
      ["au", "a\u028A"],
      ["\xE4", "\u025B"],
      ["\xF6", "\xF8"],
      ["\xFC", "y"],
      ["y", "y"],
      ["er(#", "\u0250"],
      ["e(#", "\u0259"],
      ["e(n#", "\u0259"],
      ["A)h(C", ""],
      ["A)h(#", ""],
      ["h", "h"],
      ["ig(#", "\u026A \xE7"],
      ["b(#", "p"],
      ["d(#", "t"],
      ["g(#", "k"],
      ["g", "\u0261"],
      ["A)r(#", "\u0250"],
      ["r", "\u0281"],
      ["a", "a"],
      ["e", "e"],
      ["i", "\u026A"],
      ["o", "o"],
      ["u", "u"],
      ["b", "b"],
      ["c", "k"],
      ["d", "d"],
      ["f", "f"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["s", "s"],
      ["t", "t"],
      ["x", "k s"]
    ]
  };
  var FR = {
    vowels: "aeiouy\xE0\xE2\xE4\xE9\xE8\xEA\xEB\xEE\xEF\xF4\xF6\xF9\xFB\xFC\xFF\u0153\xE6",
    rules: [
      ["eaux(#", "o"],
      ["eau", "o"],
      ["aux(#", "o"],
      ["au", "o"],
      ["oin", "w \u025B\u0303"],
      ["oi", "w a"],
      ["oy", "w a j"],
      ["ou", "u"],
      ["o\xF9", "u"],
      ["o\xFB", "u"],
      ["aill", "a j"],
      ["eill", "\u025B j"],
      ["ouill", "u j"],
      ["A)ill", "j"],
      ["ill(e", "i j"],
      ["ai", "\u025B"],
      ["a\xEE", "\u025B"],
      ["ei", "\u025B"],
      ["ay", "\u025B j"],
      ["\u0153u", "\xF8"],
      ["eu", "\xF8"],
      ["\u0153", "\u0153"],
      ["ien([^aeiouyn]", "j \u025B\u0303"],
      ["ien(#", "j \u025B\u0303"],
      ["an([^aeiouyhnm]", "\u0251\u0303"],
      ["an(#", "\u0251\u0303"],
      ["am([^aeiouyhnm]", "\u0251\u0303"],
      ["am(#", "\u0251\u0303"],
      ["en([^aeiouyhnm]", "\u0251\u0303"],
      ["en(#", "\u0251\u0303"],
      ["em([^aeiouyhnm]", "\u0251\u0303"],
      ["em(#", "\u0251\u0303"],
      ["on([^aeiouyhnm]", "\u0254\u0303"],
      ["on(#", "\u0254\u0303"],
      ["om([^aeiouyhnm]", "\u0254\u0303"],
      ["om(#", "\u0254\u0303"],
      ["ain([^aeiouyhnm]", "\u025B\u0303"],
      ["ain(#", "\u025B\u0303"],
      ["ein([^aeiouyhnm]", "\u025B\u0303"],
      ["ein(#", "\u025B\u0303"],
      ["in([^aeiouyhnm]", "\u025B\u0303"],
      ["in(#", "\u025B\u0303"],
      ["im([^aeiouyhnm]", "\u025B\u0303"],
      ["im(#", "\u025B\u0303"],
      ["un([^aeiouyhnm]", "\u0153\u0303"],
      ["un(#", "\u0153\u0303"],
      ["um(#", "\u0153\u0303"],
      ["tion", "s j \u0254\u0303"],
      ["ui", "\u0265 i"],
      ["ch", "\u0283"],
      ["gn", "\u0272"],
      ["qu", "k"],
      ["gu([eiy\xE9\xE8\xEA]", "\u0261"],
      ["\xE7", "s"],
      ["c([eiy\xE9\xE8\xEA]", "s"],
      ["c", "k"],
      ["g([eiy\xE9\xE8\xEA]", "\u0292"],
      ["g", "\u0261"],
      ["j", "\u0292"],
      ["ph", "f"],
      ["th", "t"],
      ["h", ""],
      ["A)s(A", "z"],
      ["x(#", ""],
      ["x", "k s"],
      ["r", "\u0281"],
      ["w", "w"],
      ["#C)e(#", "\u0259"],
      ["qu)e(#", "\u0259"],
      ["e(#", ""],
      ["e(s#", ""],
      ["er(#", "e"],
      ["ez(#", "e"],
      ["et(#", "\u025B"],
      ["d(#", ""],
      ["t(#", ""],
      ["s(#", ""],
      ["z(#", ""],
      ["p(#", ""],
      ["g(#", ""],
      ["\xE9", "e"],
      ["\xE8", "\u025B"],
      ["\xEA", "\u025B"],
      ["\xEB", "\u025B"],
      ["e(CC", "\u025B"],
      ["e", "\u0259"],
      ["a", "a"],
      ["\xE0", "a"],
      ["\xE2", "a"],
      ["i", "i"],
      ["\xEE", "i"],
      ["\xEF", "i"],
      ["o", "o"],
      ["\xF4", "o"],
      ["u", "y"],
      ["\xFB", "y"],
      ["\xF9", "y"],
      ["y", "i"],
      ["b", "b"],
      ["d", "d"],
      ["f", "f"],
      ["k", "k"],
      ["l", "l"],
      ["m", "m"],
      ["n", "n"],
      ["p", "p"],
      ["s", "s"],
      ["t", "t"],
      ["v", "v"],
      ["z", "z"]
    ]
  };
  var RU = {
    vowels: "\u0430\u0435\u0451\u0438\u043E\u0443\u044B\u044D\u044E\u044F",
    rules: [
      ["#)\u0435", "j e"],
      ["[\u0430\u0435\u0451\u0438\u043E\u0443\u044B\u044D\u044E\u044F\u044C\u044A])\u0435", "j e"],
      ["\u0435", "\u02B2 e"],
      ["#)\u0451", "j o"],
      ["[\u0430\u0435\u0451\u0438\u043E\u0443\u044B\u044D\u044E\u044F\u044C\u044A])\u0451", "j o"],
      ["\u0451", "\u02B2 o"],
      ["#)\u044E", "j u"],
      ["[\u0430\u0435\u0451\u0438\u043E\u0443\u044B\u044D\u044E\u044F\u044C\u044A])\u044E", "j u"],
      ["\u044E", "\u02B2 u"],
      ["#)\u044F", "j a"],
      ["[\u0430\u0435\u0451\u0438\u043E\u0443\u044B\u044D\u044E\u044F\u044C\u044A])\u044F", "j a"],
      ["\u044F", "\u02B2 a"],
      ["\u0430", "a"],
      ["\u043E", "o"],
      ["\u0443", "u"],
      ["\u044B", "\u0268"],
      ["\u044D", "e"],
      ["\u0438", "i"],
      ["\u0431", "b"],
      ["\u0432", "v"],
      ["\u0433", "\u0261"],
      ["\u0434", "d"],
      ["\u0436", "\u0290"],
      ["\u0437", "z"],
      ["\u0439", "j"],
      ["\u043A", "k"],
      ["\u043B", "l"],
      ["\u043C", "m"],
      ["\u043D", "n"],
      ["\u043F", "p"],
      ["\u0440", "r"],
      ["\u0441", "s"],
      ["\u0442", "t"],
      ["\u0444", "f"],
      ["\u0445", "x"],
      ["\u0446", "ts"],
      ["\u0447", "t\u0255"],
      ["\u0448", "\u0282"],
      ["\u0449", "\u0255\u02D0"],
      ["\u044C(A", "\u02B2"],
      ["\u044C", ""],
      ["\u044A", ""]
    ]
  };
  var PENULT = (n) => n > 1 ? n - 2 : 0;
  var STRESS = {
    en: () => 0,
    de: () => 0,
    fr: (n) => n - 1,
    it: PENULT,
    // Spanish: the last syllable when the word ends in a consonant other than n or s
    es: (n, phs) => {
      const last = phs.at(-1)?.p ?? "";
      return isVowel(last) || last === "n" || last === "s" ? PENULT(n, phs) : n - 1;
    },
    // Portuguese: the last syllable when the word ends in r, l, z, i, u or a nasal vowel
    pt: (n, phs) => /^(ɾ|h|w|z|i|u)$|̃/.test(phs.at(-1)?.p ?? "") ? n - 1 : PENULT(n, phs),
    ru: () => null
  };
  var RULES = { en: EN, es: ES, it: IT, pt: PT, de: DE, fr: FR, ru: RU };
  var GLIDING = /* @__PURE__ */ new Set(["es", "it", "pt"]);
  function glides(phs) {
    const out = [];
    for (let i = 0; i < phs.length; i++) {
      const { p, at } = phs[i];
      const weak = (p === "i" || p === "u") && phs[i - 1]?.p !== "\u02C8";
      const prev = out.at(-1), next = phs[i + 1];
      if (weak && next && isVowel(next.p)) {
        out.push({ p: p === "i" ? "j" : "w", at });
        continue;
      }
      if (weak && prev && isVowel(prev.p) && prev.p.length === 1) {
        prev.p += p;
        continue;
      }
      out.push({ p, at });
    }
    return out;
  }
  function spell(word, lang) {
    let phs = applyRules(word, RULES[lang] ?? EN);
    if (GLIDING.has(lang)) phs = glides(phs);
    if (phs.some((p) => p.p === "\u02C8")) return phs;
    const vowels = phs.map((p, i) => isVowel(p.p) ? i : -1).filter((i) => i >= 0);
    const k = (STRESS[lang] ?? STRESS.en)(vowels.length, phs);
    if (k === null || vowels[k] === void 0) return phs;
    const at = vowels[k];
    return [...phs.slice(0, at), { p: "\u02C8", at: phs[at].at }, ...phs.slice(at)];
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/syllable.ts
  var RHYME = {
    // a diphthong keeps its glide over a nasal after it: I'm is ai, not an
    a: { "": "a", n: "an", ng: "ang" },
    ai: { "": "ai", n: "ai", ng: "ai" },
    ao: { "": "ao", n: "ao", ng: "ao" },
    e: { "": "e", n: "en", ng: "eng" },
    ei: { "": "ei", n: "en", ng: "eng" },
    i: { "": "i", n: "in", ng: "ing" },
    o: { "": "o", n: "ong", ng: "ong" },
    ou: { "": "ou", n: "ou", ng: "ou" },
    u: { "": "u", n: "un", ng: "ong" },
    v: { "": "v", n: "vn", ng: "iong" }
  };
  var AFTER_I = {
    a: "ia",
    an: "ian",
    ang: "iang",
    ao: "iao",
    ai: "ia",
    e: "ie",
    ei: "ie",
    en: "in",
    eng: "ing",
    o: "iu",
    ou: "iu",
    ong: "iong",
    u: "iu",
    un: "in",
    i: "i",
    in: "in",
    ing: "ing",
    v: "v",
    vn: "vn",
    iong: "iong"
  };
  var AFTER_U = {
    a: "ua",
    an: "uan",
    ang: "uang",
    ai: "uai",
    ao: "uo",
    e: "uo",
    ei: "ui",
    en: "un",
    eng: "ong",
    o: "uo",
    ou: "uo",
    ong: "ong",
    i: "ui",
    in: "un",
    ing: "ong",
    u: "u",
    un: "un",
    v: "v",
    vn: "vn",
    iong: "iong"
  };
  var PALATAL2 = { k: "q", g: "j", h: "x", s: "x", sh: "x", z: "j", zh: "j", c: "q", ch: "q" };
  function bare(f) {
    if (f === "i" || f === "in" || f === "ing") return "y" + f;
    if (f === "u") return "wu";
    if (f === "v") return "yu";
    if (f === "vn") return "yun";
    if (f === "iu") return "you";
    if (f === "ui") return "wei";
    if (f === "un") return "wen";
    if (f === "ong") return "weng";
    if (f.startsWith("i")) return "y" + f.slice(1);
    if (f.startsWith("u")) return "w" + f.slice(1);
    return f;
  }
  function bankKey(s, has) {
    const rhyme = RHYME[s.nucleus][s.coda];
    let c = s.initial, glide = s.glide;
    if ((c === "w" || c === "y") && !glide) {
      glide = c === "w" ? "u" : "i";
      c = "";
    }
    let f = glide === "i" ? AFTER_I[rhyme] ?? rhyme : glide === "u" ? AFTER_U[rhyme] ?? rhyme : rhyme;
    if (f.startsWith("i") && PALATAL2[c]) c = PALATAL2[c];
    if (f.startsWith("v") && c && c !== "n" && c !== "l") f = "u" + f.slice(1);
    if ((c === "j" || c === "q" || c === "x") && !f.startsWith("i") && !f.startsWith("u")) f = AFTER_I[f] ?? "i" + f;
    const join2 = (i, fin) => i ? i + fin : bare(fin);
    const plain = RHYME[s.nucleus][""];
    const nasal = s.coda ? [RHYME.e[s.coda], RHYME.a[s.coda], RHYME.u[s.coda]] : [];
    const tries = [
      join2(c, f),
      join2(c, rhyme),
      c && join2(c, "u" + plain),
      c && join2(c, plain + "i"),
      ...nasal.map((r) => c && join2(c, r)),
      join2(c, plain),
      c && join2(c, "e"),
      c && join2(c, "u"),
      c && join2(c, "a"),
      bare(f),
      bare(rhyme),
      "a"
    ];
    return tries.find((k) => k && has(k)) ?? null;
  }

  // References/coopanion-upstream/packages/cortico-world-desktop-pet/src/speech/index.ts
  var LATIN_RULES = { fr: "fr", de: "de", "es-419": "es", "pt-BR": "pt", it: "it" };
  var WEAK = new Set("\u7684\u4E86\u5417\u5462\u554A\u5440\u5427\u54E6\u5566\u4E48\u7740\u8FC7");
  var DIGITS = ["ling", "yi", "er", "san", "si", "wu", "liu", "qi", "ba", "jiu"];
  var MARKS2 = /[,.!?;:…~，。！？；：、～]/;
  var SENTENCE = /[。！？!?\n]/;
  var ARPA = {
    AA: "\u0251",
    AE: "\xE6",
    AH: "\u028C",
    AO: "\u0254",
    AW: "a\u028A",
    AY: "a\u026A",
    EH: "\u025B",
    ER: "\u025D",
    EY: "e\u026A",
    IH: "\u026A",
    IY: "i",
    OW: "o\u028A",
    OY: "\u0254\u026A",
    UH: "\u028A",
    UW: "u",
    B: "b",
    CH: "t\u0283",
    D: "d",
    DH: "\xF0",
    F: "f",
    G: "\u0261",
    HH: "h",
    JH: "d\u0292",
    K: "k",
    L: "l",
    M: "m",
    N: "n",
    NG: "\u014B",
    P: "p",
    R: "\u0279",
    S: "s",
    SH: "\u0283",
    T: "t",
    TH: "\u03B8",
    V: "v",
    W: "w",
    Y: "j",
    Z: "z",
    ZH: "\u0292"
  };
  var JA_LONGEST = 8;
  var SpeechText = class {
    /** `dataDir`: src/speech/data; `bankFile`: the bank's manifest (web/speech/zh.json). */
    constructor(dataDir, bankFile) {
      __publicField(this, "dataDir", dataDir);
      __publicField(this, "bankFile", bankFile);
      __publicField(this, "bank", null);
      __publicField(this, "zh", null);
      __publicField(this, "en", null);
      __publicField(this, "ja", null);
      __publicField(this, "has", (key) => {
        this.bank ?? (this.bank = new Set(Object.keys(JSON.parse(readFileSync(this.bankFile, "utf8")).units)));
        return this.bank.has(key);
      });
    }
    tsv(name) {
      const map = /* @__PURE__ */ new Map();
      for (const line of gunzipSync(readFileSync(join(this.dataDir, name))).toString("utf8").split(/\r?\n/)) {
        const tab = line.indexOf("	");
        if (tab > 0) map.set(line.slice(0, tab), line.slice(tab + 1));
      }
      return map;
    }
    han(ch) {
      if (!this.zh) {
        this.zh = /* @__PURE__ */ new Map();
        const table = JSON.parse(readFileSync(join(this.dataDir, "zh.json"), "utf8"));
        for (const [k, chars] of Object.entries(table)) for (const c of chars) this.zh.set(c, [k.slice(0, -1), Number(k.slice(-1))]);
      }
      return this.zh.get(ch);
    }
    /** Japanese readings: the Jōyō appendix's words, then IPADIC's (data/ja-ipadic.tsv.gz), then Unihan's per kanji (data/ja-unihan.tsv.gz). */
    japanese() {
      if (!this.ja) {
        const words = this.tsv("ja-ipadic.tsv.gz"), kanji = this.tsv("ja-unihan.tsv.gz");
        this.ja = {
          word: (w) => JUKUJIKUN[w] ?? words.get(w),
          longest: JA_LONGEST,
          kanji: (k) => {
            const v = kanji.get(k);
            if (v === void 0) return void 0;
            const [on = "", kun = ""] = v.split("|");
            return { on: on ? on.split(",") : [], kun: kun ? kun.split(",") : [] };
          }
        };
      }
      return this.ja;
    }
    keyed(syllables, out) {
      for (const s of syllables) {
        const key = bankKey(s, this.has);
        if (key) out.push({ at: s.at, key, tone: 0, stress: s.stress, weak: false });
      }
    }
    /** An English word starting at `at` in the text: its dictionary pronunciation, else the spelling rules. */
    english(word, at) {
      this.en ?? (this.en = this.tsv("en.tsv.gz"));
      const arpa = this.en.get(word.toLowerCase());
      if (!arpa) return offset(spell(word.toLowerCase(), "en"), at);
      const phones = arpa.split(" ");
      const out = [];
      phones.forEach((a, k) => {
        const where = at + Math.floor(k * word.length / phones.length);
        const base = a.replace(/\d$/, "");
        if (a.endsWith("1")) out.push({ p: "\u02C8", at: where });
        out.push({ p: base === "AH" && a.endsWith("0") ? "\u0259" : ARPA[base] ?? "", at: where });
      });
      return out.filter((p) => p.p);
    }
    /** The units `text` is spoken as, in `language` (the app's). */
    units(text, language) {
      const items = [];
      const latin = LATIN_RULES[language] ?? "en";
      const japaneseAt = /* @__PURE__ */ new Set();
      let from = 0;
      for (let i2 = 0; i2 <= text.length; i2++) {
        if (i2 < text.length && !SENTENCE.test(text[i2])) continue;
        const sentence = text.slice(from, i2);
        if (language === "ja" || [...sentence].some(isKana)) for (let k = from; k < i2; k++) japaneseAt.add(k);
        from = i2 + 1;
      }
      let i = 0;
      while (i < text.length) {
        const ch = text[i];
        const runOf = (test) => {
          let j = i;
          while (j < text.length && test(text[j])) j++;
          return j;
        };
        if (isKana(ch) || isKanji(ch) && japaneseAt.has(i)) {
          const j = runOf((c) => isKana(c) || isKanji(c));
          this.keyed(ipaSyllables(japanesePhonemes(text.slice(i, j), i, this.japanese())), items);
          i = j;
          continue;
        }
        if (isKanji(ch)) {
          const h = this.han(ch);
          if (h && this.has(h[0])) items.push({ at: i, key: h[0], tone: h[1], stress: false, weak: WEAK.has(ch) });
          i++;
          continue;
        }
        if (/[가-힣]/.test(ch)) {
          const j = runOf((c) => /[가-힣]/.test(c));
          this.keyed(ipaSyllables(hangulPhonemes(text.slice(i, j), i)), items);
          i = j;
          continue;
        }
        if (/\p{Script=Cyrillic}/u.test(ch)) {
          const j = runOf((c) => /\p{Script=Cyrillic}/u.test(c));
          this.keyed(ipaSyllables(offset(spell(text.slice(i, j).toLowerCase(), "ru"), i)), items);
          i = j;
          continue;
        }
        if (/\p{Script=Latin}/u.test(ch)) {
          const j = runOf((c) => /[\p{Script=Latin}']/u.test(c));
          const word = text.slice(i, j).replace(/'+$/, "");
          this.keyed(ipaSyllables(latin === "en" ? this.english(word, i) : offset(spell(word.toLowerCase(), latin), i)), items);
          i = j;
          continue;
        }
        if (/[0-9]/.test(ch)) items.push({ at: i, key: DIGITS[Number(ch)], tone: 0, stress: false, weak: false });
        i++;
      }
      return phrases(text, items);
    }
  };
  function offset(phs, start) {
    return phs.map((p) => ({ p: p.p, at: p.at + start }));
  }
  function phrases(text, items) {
    items.sort((a, b) => a.at - b.at);
    const out = [];
    let start = 0;
    for (let u = 0; u <= items.length; u++) {
      const prev = u > 0 ? items[u - 1].at : -1, next = u < items.length ? items[u].at : text.length;
      const between = text.slice(prev + 1, next);
      if (u < items.length && !MARKS2.test(between)) continue;
      const end = u === items.length ? text.slice(prev + 1).match(/[.!?…~。！？～]+/)?.[0] ?? "\u3002" : between.replace(/[^,.!?;:…~，。！？；：、～]/g, "");
      for (let k = start; k < u; k++) out.push({ ...items[k], pos: k - start, of: u - start, end });
      start = u;
    }
    return out;
  }

  // <stdin>
  var speech;
  function units(text, language) {
    speech ?? (speech = new SpeechText("data", "bank.json"));
    return speech.units(text, language);
  }
  return __toCommonJS(stdin_exports);
})();
