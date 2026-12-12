/* Public hero line & ground modules, adapted for the Mac stage. See SOURCE.json. */
const Presentation = (() => {
"use strict";
const page = (() => {
    let e = {
        "data-scope": "",
        "data-play": "",
        "data-hero-mock": "",
        "data-day-tint": "",
        "data-no-gradient": "",
      },
      t = "[data-page]",
      a = () => document.querySelector(t);
    function s(L, t) {
      for (let s of [
        a(),
        (function () {
          let L = a();
          if (!L) return null;
          let t = L.closest("[data-scope]");
          if (t) return t;
          let s = L.parentElement;
          if (!s || "MAIN" === s.tagName) return null;
          for (let [L, t] of Object.entries(e)) s.setAttribute(L, t);
          return s;
        })(),
      ])
        s && (null === t ? s.removeAttribute(L) : s.setAttribute(L, t));
    }

return { HERO_MEDIA: ".HeroIllustration__media", pageMark:a, setPageState:s, onPage: el => !!el.closest("main")?.querySelector(t) };
})();
const line = ((t) => {
    function a() {
      let L = document.querySelector("main");
      if (!L) return !1;
      let e = document.createElement("i");
      ((e.style.cssText = "display:none;color:var(--theme-background-primary)"),
        L.append(e));
      let t = /rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)/.exec(
        getComputedStyle(e).color,
      );
      return (e.remove(), t)
        ? (0.2126 * t[1] + 0.7152 * t[2] + 0.0722 * t[3]) / 255 < 0.3
        : 0.3 >
            ((L) => {
              let e = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(L.trim());
              if (!e) return 1;
              let t = 3 === e[1].length ? e[1].replace(/./g, "$&$&") : e[1];
              return (
                (0.2126 * parseInt(t.slice(0, 2), 16) +
                  0.7152 * parseInt(t.slice(2, 4), 16) +
                  0.0722 * parseInt(t.slice(4, 6), 16)) /
                255
              );
            })(
              getComputedStyle(L).getPropertyValue(
                "--theme-background-primary",
              ),
            );
    }
    let s = { at: -1e9, color: "" };
    function i() {
      let L = performance.now();
      if (L - s.at < 500) return s.color;
      let e = getComputedStyle(document.documentElement),
        t = a()
          ? e.getPropertyValue("--color-gray-750").trim() || "#30302e"
          : e.getPropertyValue("--color-gray-250").trim() || "#dedcd1";
      return ((s = { at: L, color: t }), t);
    }
    function n(L) {
      let e = (0, t.pageMark)(),
        i = window.matchMedia("(prefers-color-scheme: dark)"),
        n = () => {
          e &&
            ((0, t.setPageState)("data-ground", a() ? "dark" : null),
            (s = { at: -1e9, color: "" }),
            L?.());
        };
      return (
        n(),
        i.addEventListener("change", n),
        () => i.removeEventListener("change", n)
      );
    }
    function o(L) {
      let e = "",
        t = [];
      return (a, s, i) => {
        let n = `${a},${s},${i}`;
        return (
          n !== e &&
            ((e = n),
            (t = Array.from({ length: i + 1 }, (e, t) => {
              let n = L.getPointAtLength(a + ((s - a) * t) / i);
              return { x: n.x, y: n.y };
            }))),
          t
        );
      };
    }
    let l =
        "M-1200 -630C-800 -330 -300 50 -163.4 150C-90 204 20 251 110 251C165 251 205 231 226.1 200C242.5 175.9 239.4 154 227.8 154C216.2 154 200 175.9 201.9 200C203.9 224.1 225.3 246 255.2 246C285.1 246 319.6 224.1 336 200C352.4 175.9 349.3 154 337.8 154C326.2 154 309.9 175.9 311.9 200C313.8 224.1 335.3 246 365.1 246C425 246 470 122 525 52C570 -5 620 -38 665 -43C740 -51 830 -58 901.5 -72C940 -80 985 -95 1020 -107C1200 -169 1800 -350 2400 -450",
      r = [
        [0, 0, 0, 0],
        [1.9, 2.7, 1.3, 3.1],
        [3.8, 5.1, 2.9, 0.7],
        [5.3, 1.1, 4.6, 2.2],
      ],
      d = "#cbcadb";
    function c({ color: L = d, play: a = !1 }) {
      let s = a
          ? "M-360 200C-240 228 -60 240 80 236S380 225 470 170S500 55 415 52S325 150 350 210S470 235 620 200S900 150 1180 20"
          : l,
        n = a ? 9 : 6.5;
          let e = document.querySelector("main section"),
            l = document.querySelector(t.HERO_MEDIA),
            c = (0, t.pageMark)();
          if (c?.hasAttribute("data-no-swoops")) return;
          if ("0" === new URLSearchParams(location.search).get("swoops"))
            return (
              (0, t.setPageState)("data-no-swoops", ""),
              () => (0, t.setPageState)("data-no-swoops", null)
            );
          let p = !!c?.hasAttribute("data-no-gradient"),
            h =
              p || "0" === new URLSearchParams(location.search).get("gradient");
          h && (0, t.setPageState)("data-no-gradient", "");
          let u = () => {
              p || (0, t.setPageState)("data-no-gradient", null);
            },
            C =
              a && "color" !== new URLSearchParams(location.search).get("line")
                ? i
                : null,
            m = () => (C ? C() : a ? "#dddce8" : h ? d : L);
          if (!e || !l) return u;
          let v = document.createElement("canvas");
          ((v.dataset.heroSwoop = ""),
            v.setAttribute("aria-hidden", "true"),
            (v.style.cssText =
              "position:absolute;top:0;left:0;z-index:-1;pointer-events:none"));
          let f = { position: e.style.position, isolation: e.style.isolation };
          ("static" === getComputedStyle(e).position &&
            (e.style.position = "relative"),
            (e.style.isolation = "isolate"),
            e.prepend(v));
          let w = new Path2D(s),
            g = document.createElementNS("http://www.w3.org/2000/svg", "path");
          g.setAttribute("d", s);
          let y = g.getTotalLength(),
            M = o(g),
            b = window.matchMedia("(prefers-reduced-motion: reduce)").matches,
            k = +!!b,
            x = 0,
            Z = 0,
            E = { key: "", from: 0, to: 0 },
            S = () => {
              let L = e.getBoundingClientRect(),
                t = l.getBoundingClientRect(),
                s = window.innerWidth >= (a ? 981 : 768);
              if (((v.style.display = s ? "block" : "none"), !s)) return;
              let i = Math.round(L.width),
                o = Math.round(L.height) + 96 * !!a,
                d = Math.min(window.devicePixelRatio || 1, 2);
              (v.width !== i * d || v.height !== o * d) &&
                ((v.style.width = i + "px"),
                (v.style.height = o + "px"),
                (v.width = i * d),
                (v.height = o * d));
              let c = v.getContext("2d");
              if (!c) return;
              let p = 0.51 * t.width,
                h = p / 260,
                u = t.left + t.width / 2 - L.left - 661 * h,
                C =
                  t.left - L.left > 0.25 * i
                    ? o - 24 - 254.25 * h
                    : t.top + t.height / 2 - L.top - (2.074 * p) / 2 + 99 * h,
                f = [i, o, u.toFixed(1), C.toFixed(1), h.toFixed(4)].join();
              if (f !== E.key) {
                E = { key: f, from: y, to: 0 };
                for (let L = 0; L <= 600; L++) {
                  let e = (y * L) / 600,
                    t = g.getPointAtLength(e),
                    a = u + t.x * h,
                    s = C + t.y * h;
                  a < -20 ||
                    a > i + 20 ||
                    s < -20 ||
                    s > o + 20 ||
                    ((E.from = Math.min(E.from, e)),
                    (E.to = Math.max(E.to, e)));
                }
              }
              let { from: b, to: S } = E;
              if (
                (c.setTransform(d, 0, 0, d, 0, 0),
                c.clearRect(0, 0, i, o),
                !(S <= b) && !(k <= 0))
              ) {
                if ((c.translate(u, C), c.scale(h, h), a)) {
                  let L = b + (S - b) * Math.min(x, k),
                    e = b + (S - b) * k;
                  if (e - L < 1) return;
                  let t = Math.max(2, Math.ceil((e - L) / 2.5)),
                    a = M(L, e, t),
                    s = r[Z],
                    i = [],
                    n = [];
                  for (let o of (a.forEach((o, l) => {
                    let r = L + ((e - L) * l) / t,
                      d = a[Math.max(0, l - 1)],
                      c = a[Math.min(t, l + 1)],
                      p = Math.hypot(c.x - d.x, c.y - d.y) || 1,
                      h = -(c.y - d.y) / p,
                      u = (c.x - d.x) / p,
                      C =
                        0.9 *
                        (0.65 * Math.sin((6.283 * r) / 380 + 1.3 + s[0]) +
                          0.35 * Math.sin((6.283 * r) / 150 + 4.1 + s[1])),
                      m = (L) =>
                        0.3 + 0.7 * (1 - Math.pow(1 - Math.min(1, L / 46), 2)),
                      v =
                        (9 *
                          (1 +
                            0.26 *
                              (0.6 * Math.sin((6.283 * r) / 260 + 0.7 + s[2]) +
                                0.4 *
                                  Math.sin((6.283 * r) / 110 + 2.9 + s[3]))) *
                          m(r - L) *
                          m(e - r)) /
                        2;
                    (i.push([o.x + h * (C + v), o.y + u * (C + v)]),
                      n.push([o.x + h * (C - v), o.y + u * (C - v)]));
                  }),
                  (c.fillStyle = m()),
                  c.beginPath(),
                  [...i, ...n.reverse()].forEach(([L, e], t) =>
                    t ? c.lineTo(L, e) : c.moveTo(L, e),
                  ),
                  c.closePath(),
                  c.fill(),
                  [0, i.length - 1])) {
                    let L = i[o],
                      e = n[n.length - 1 - o];
                    (c.beginPath(),
                      c.arc(
                        (L[0] + e[0]) / 2,
                        (L[1] + e[1]) / 2,
                        Math.hypot(L[0] - e[0], L[1] - e[1]) / 2,
                        0,
                        6.2832,
                      ),
                      c.fill());
                  }
                  return;
                }
                ((c.strokeStyle = m()),
                  (c.lineWidth = n),
                  (c.lineCap = "round"),
                  c.setLineDash([(S - b) * k, 2 * y]),
                  (c.lineDashOffset = -b),
                  c.stroke(w));
              }
            };
          S();
          let $ = 0,
            T = 0,
            P = 0,
            A = window.scrollY,
            H = (L) => {
              T = 0;
              let e = P && L ? Math.min(100, L - P) : 1e3 / 60;
              ((P = L ?? 0),
                (A = L
                  ? A +
                    (window.scrollY - A) * (1 - Math.pow(0.9, e / (1e3 / 60)))
                  : window.scrollY));
              let t = Math.abs(window.scrollY - A) >= 0.5;
              t || (A = window.scrollY);
              let a = Math.min(1, Math.max(0, A / (0.25 * window.innerHeight))),
                s = a < 0.5 ? 2 * a * a : 1 - Math.pow(-2 * a + 2, 2) / 2,
                i = document.querySelector(
                  "#day .story",
                ),
                n = Math.min(
                  1,
                  Math.max(
                    0,
                    1 -
                      (i?.parentElement
                        ? i.parentElement.getBoundingClientRect().top -
                          (parseFloat(getComputedStyle(i).top) || 0) +
                          (window.scrollY - A)
                        : 1 / 0) /
                        (0.12 * window.innerHeight),
                  ),
                ),
                o = L ? e / 1e3 : 1,
                l = (L, e) =>
                  0.002 > Math.abs(e - L)
                    ? e
                    : L + Math.min(o, Math.max(-o, e - L)),
                r = l(k, s),
                d = l(x, n);
              ((r !== s || d !== n) && (t = !0),
                t ? (T = requestAnimationFrame(H)) : (P = 0),
                (r !== k || d !== x) &&
                  ((x = d),
                  (v.dataset.gone = x.toFixed(2)),
                  (k = r),
                  (v.dataset.shown = k.toFixed(2)),
                  S()));
            },
            N = () => {
              T ||= requestAnimationFrame(H);
            };
          if (a && !b)
            (H(),
              (v.dataset.shown = k.toFixed(2)),
              window.addEventListener("scroll", N, { passive: !0 }));
          else if (!b) {
            let L = performance.now() + 250,
              e = (t) => {
                let a = Math.min(1, Math.max(0, (t - L) / 1600));
                ((k =
                  a < 0.5 ? 4 * a * a * a : 1 - Math.pow(-2 * a + 2, 3) / 2),
                  (v.dataset.shown = k.toFixed(2)),
                  S(),
                  a < 1 && ($ = requestAnimationFrame(e)));
              };
            $ = requestAnimationFrame(e);
          }
          let R =
              a && !b
                ? window.setInterval(() => {
                    k <= 0 ||
                      e.getBoundingClientRect().bottom < 0 ||
                      ((Z = (Z + 1) % 4), S());
                  }, 1e3 / 6)
                : 0,
            I = new ResizeObserver(S);
          return (
            I.observe(e),
            window.addEventListener("resize", S),
            () => {
              (u(),
                I.disconnect(),
                window.clearInterval(R),
                cancelAnimationFrame($),
                cancelAnimationFrame(T),
                window.removeEventListener("scroll", N),
                window.removeEventListener("resize", S),
                v.remove(),
                (e.style.position = f.position),
                (e.style.isolation = f.isolation));
            }
          );

}
return {mount:c, LINE:l, markGround:n, playLineColor:i, linePoints:o};
})(page);
return { mountLine: line.mount, path: line.LINE, ground: line.markGround };
})();
