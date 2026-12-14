import Foundation

/// Broad-band physical craft-desk foley engine.
/// Every sound is generated from noise/impulse excitation through heavily damped,
/// inharmonic structural modes (Q <= 3.5) and stochastic fiber-grain filters —
/// zero oscillators, zero harmonic bells, zero musical chimes or digital beeps.
package struct PlaudeFoleyGrain {
    package enum Surface: Sendable {
        case paper
        case wood
        case walnut
        case maple
        case card
        case ink
        case felt
        case latch
    }

    private let surface: Surface
    private let broad: Double
    private let base: Double
    private let polish: Double
    private let density: Double
    private var rng: UInt32
    private var fast = 0.0, slow = 0.0, smooth = 0.0, movement = 0.0

    package init(_ surface: Surface, rate: Double, shade: Double, seed: UInt32) {
        self.surface = surface
        rng = seed == 0 ? 41 : seed
        let color = max(0.72, min(1.28, shade))
        func pole(_ hz: Double) -> Double { 1 - exp(-2 * .pi * hz / rate) }
        let wooden = surface == .wood || surface == .walnut || surface == .maple || surface == .latch
        broad = pole((wooden ? 710 : 1050) * color)
        base = pole(wooden ? 84 : 290)
        polish = pole(970)
        density = pole(wooden ? 170 : 48)
    }

    package mutating func next() -> Double {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        let x = Double(rng) / Double(UInt32.max) * 2 - 1
        fast += (x - fast) * broad
        slow += (x - slow) * base
        smooth += (fast - slow - smooth) * polish
        movement += (abs(x) - movement) * density
        let wooden = surface == .wood || surface == .walnut || surface == .maple || surface == .latch
        return smooth * (wooden ? 3.2 : 1.45 + 4.1 * movement)
    }
}

/// Seven-material physical foley renderer shared by Plaude UI and Cuet.
package enum PlaudeDeskFoley {
    package enum Material: Sendable {
        /// Deep walnut desk / hollow wood knock (inharmonic low-Q modes).
        case walnut
        /// Crisp maple detent / wooden keycap touch.
        case maple
        /// Cotton paper folio (air displacement + slip-stick fiber micro-crinkle).
        case paper
        /// Smooth cardstock / index card sliding across a wooden desk.
        case card
        /// Fountain-pen nib gliding lightly across fine cotton paper.
        case ink
        /// Soft wool felt desk blotter / cushioned muted stop.
        case felt
        /// Ultra-damped wooden pen-cap / matte stoneware precision latch.
        case latch
    }

    package struct Layer: Sendable {
        package var material: Material
        package var at: Double
        package var dur: Double
        package var vol: Double
        package var shade: Double
        package var shadeEnd: Double?
        package var pan: Double
        package var crisp: Double
        package var attack: Double?
        package var seed: UInt32

        package init(
            _ material: Material,
            at: Double,
            dur: Double,
            vol: Double,
            shade: Double = 1.0,
            shadeEnd: Double? = nil,
            pan: Double = 0.0,
            crisp: Double = 0.55,
            attack: Double? = nil,
            seed: UInt32 = 0
        ) {
            self.material = material
            self.at = at
            self.dur = dur
            self.vol = vol
            self.shade = shade
            self.shadeEnd = shadeEnd
            self.pan = pan
            self.crisp = crisp
            self.attack = attack
            self.seed = seed
        }
    }

    private struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        init(bandpass freq: Double, q: Double, rate: Double) {
            let f = max(20, min(rate * 0.45, freq))
            let w = 2 * .pi * f / rate
            let c = cos(w), s = sin(w)
            let alpha = s / (2 * max(0.15, q))
            let a0 = 1 + alpha
            b0 = alpha / a0; b1 = 0; b2 = -alpha / a0
            a1 = (-2 * c) / a0; a2 = (1 - alpha) / a0
        }

        init(lowpass freq: Double, q: Double, rate: Double) {
            let f = max(20, min(rate * 0.45, freq))
            let w = 2 * .pi * f / rate
            let c = cos(w), s = sin(w)
            let alpha = s / (2 * max(0.15, q))
            let a0 = 1 + alpha
            b0 = ((1 - c) * 0.5) / a0; b1 = (1 - c) / a0; b2 = b0
            a1 = (-2 * c) / a0; a2 = (1 - alpha) / a0
        }

        init(highpass freq: Double, q: Double, rate: Double) {
            let f = max(20, min(rate * 0.45, freq))
            let w = 2 * .pi * f / rate
            let c = cos(w), s = sin(w)
            let alpha = s / (2 * max(0.15, q))
            let a0 = 1 + alpha
            b0 = ((1 + c) * 0.5) / a0; b1 = -(1 + c) / a0; b2 = b0
            a1 = (-2 * c) / a0; a2 = (1 - alpha) / a0
        }

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    private struct RNG {
        var state: UInt32
        init(_ seed: UInt32) { state = seed == 0 ? 41 : seed }
        mutating func next() -> Double {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            return Double(state) / Double(UInt32.max) * 2 - 1
        }
    }

    @inline(__always)
    private static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    @inline(__always)
    private static func pole(_ hz: Double, rate: Double) -> Double {
        1 - exp(-2 * .pi * hz / rate)
    }

    private static func renderLayer(_ layer: Layer, rate: Double, ordinal: Int) -> [Double] {
        let dur = max(0.004, layer.dur)
        let n = max(1, Int(ceil(dur * rate)))
        let shade = max(0.65, min(1.45, layer.shade))
        let atHash = UInt32(truncatingIfNeeded: Int(layer.at * 100_000))
        let derivedSeed: UInt32 = layer.seed != 0
            ? layer.seed
            : (2_654_435_761 ^ UInt32(truncatingIfNeeded: ordinal) &* 1_013_904_223 ^ atHash &* 1_664_525)
        var rng = RNG(derivedSeed)
        var out = [Double](repeating: 0, count: n)

        switch layer.material {
        case .walnut:
            let f1 = 235 * shade
            let f2 = f1 * 2.37
            let f3 = min(rate * 0.32, f1 * 4.18)
            var m1 = Biquad(bandpass: f1, q: 2.9, rate: rate)
            var m2 = Biquad(bandpass: f2, q: 3.4, rate: rate)
            var m3 = Biquad(bandpass: f3, q: 2.1, rate: rate)
            var lp = Biquad(lowpass: 1850 * shade, q: 0.72, rate: rate)
            let imp = min(0.0055, dur * 0.22)
            for i in 0..<n {
                let t = Double(i) / rate
                let noise = rng.next()
                let exc: Double
                if t < imp {
                    exc = pow(sin(.pi * t / max(1e-6, imp)), 1.25) * (0.52 + 0.48 * noise)
                } else {
                    exc = noise * 0.032 * exp(-(t - imp) / 0.007)
                }
                let y = lp.process(m1.process(exc) * 2.2 + m2.process(exc) * 1.75 + m3.process(exc) * 0.78)
                let decay = exp(-t / max(0.010, dur * 0.30))
                let tail = smoothstep((dur - t) / min(0.014, dur * 0.35))
                out[i] = y * decay * tail * layer.vol
            }

        case .maple:
            let f1 = 360 * shade
            let f2 = min(rate * 0.35, f1 * 2.43)
            let f3 = min(rate * 0.40, f1 * 3.91)
            var m1 = Biquad(bandpass: f1, q: 2.6, rate: rate)
            var m2 = Biquad(bandpass: f2, q: 3.0, rate: rate)
            var m3 = Biquad(bandpass: f3, q: 1.7, rate: rate)
            var lp = Biquad(lowpass: 2200 * min(1.2, shade), q: 0.75, rate: rate)
            let imp = min(0.0032, dur * 0.25)
            for i in 0..<n {
                let t = Double(i) / rate
                let noise = rng.next()
                let exc: Double
                if t < imp {
                    exc = pow(sin(.pi * t / max(1e-6, imp)), 1.1) * (0.45 + 0.55 * noise)
                } else {
                    exc = noise * 0.02 * exp(-(t - imp) / 0.004)
                }
                let y = lp.process(m1.process(exc) * 1.9 + m2.process(exc) * 1.65 + m3.process(exc) * 0.75)
                let decay = exp(-t / max(0.006, dur * 0.28))
                let tail = smoothstep((dur - t) / min(0.008, dur * 0.35))
                out[i] = y * decay * tail * layer.vol
            }

        case .latch:
            let f1 = 440 * shade
            let f2 = min(rate * 0.38, f1 * 2.61)
            let f3 = min(rate * 0.42, 1950 * shade)
            var m1 = Biquad(bandpass: f1, q: 2.3, rate: rate)
            var m2 = Biquad(bandpass: f2, q: 2.8, rate: rate)
            var m3 = Biquad(bandpass: f3, q: 1.5, rate: rate)
            var lp = Biquad(lowpass: 2600, q: 0.72, rate: rate)
            let imp = min(0.0022, dur * 0.20)
            for i in 0..<n {
                let t = Double(i) / rate
                let noise = rng.next()
                let exc = t < imp ? sin(.pi * t / max(1e-6, imp)) * (0.50 + 0.50 * noise) : 0
                let y = lp.process(m1.process(exc) * 1.55 + m2.process(exc) * 1.7 + m3.process(exc) * 0.95)
                let decay = exp(-t / max(0.005, dur * 0.26))
                let tail = smoothstep((dur - t) / min(0.007, dur * 0.35))
                out[i] = y * decay * tail * layer.vol
            }

        case .paper:
            var airBp = Biquad(bandpass: 460 * shade, q: 0.95, rate: rate)
            var fibBp = Biquad(bandpass: 1680 * shade, q: 1.25, rate: rate)
            var lp = Biquad(lowpass: 2850 * min(1.15, shade), q: 0.70, rate: rate)
            var crinkle = 0.4
            let crinkleRate = pole(58 * shade, rate: rate)
            let atk = layer.attack ?? dur * 0.28
            for i in 0..<n {
                let t = Double(i) / rate
                let x1 = rng.next()
                let x2 = rng.next()
                let burst = abs(x2) > 0.78 ? 1.0 : 0.18
                crinkle += (burst - crinkle) * crinkleRate
                let y = lp.process(airBp.process(x1) * 1.35 + fibBp.process(x1) * (0.35 + 1.55 * crinkle) * layer.crisp)
                let env: Double
                if t < atk {
                    env = smoothstep(t / max(1e-5, atk))
                } else {
                    env = pow(1 - min(1, (t - atk) / max(1e-5, dur - atk)), 1.45)
                }
                out[i] = y * env * layer.vol
            }

        case .card:
            let s0 = shade
            let s1 = layer.shadeEnd ?? (shade * 1.25)
            var bodyBp = Biquad(bandpass: 520 * s0, q: 1.05, rate: rate)
            var edgeBp = Biquad(bandpass: 1320 * s0, q: 1.35, rate: rate)
            var lp = Biquad(lowpass: 2300, q: 0.70, rate: rate)
            let atk = layer.attack ?? dur * 0.25
            var tex = 0.5
            let texRate = pole(34, rate: rate)
            for i in 0..<n {
                let t = Double(i) / rate
                let p = t / max(1e-5, dur)
                if i % 48 == 0 && i > 0 {
                    let cs = s0 + (s1 - s0) * p
                    var nextBody = Biquad(bandpass: 520 * cs, q: 1.05, rate: rate)
                    nextBody.x1 = bodyBp.x1; nextBody.x2 = bodyBp.x2; nextBody.y1 = bodyBp.y1; nextBody.y2 = bodyBp.y2
                    bodyBp = nextBody
                    var nextEdge = Biquad(bandpass: 1320 * cs, q: 1.35, rate: rate)
                    nextEdge.x1 = edgeBp.x1; nextEdge.x2 = edgeBp.x2; nextEdge.y1 = edgeBp.y1; nextEdge.y2 = edgeBp.y2
                    edgeBp = nextEdge
                }
                let x = rng.next()
                tex += (abs(x) - tex) * texRate
                let y = lp.process(bodyBp.process(x) * 1.4 + edgeBp.process(x) * (0.30 + 0.95 * tex))
                let env = t < atk
                    ? smoothstep(t / max(1e-5, atk))
                    : pow(smoothstep((dur - t) / max(1e-5, dur - atk)), 1.2)
                out[i] = y * env * layer.vol
            }

        case .ink:
            var nibBp = Biquad(bandpass: 1420 * shade, q: 1.55, rate: rate)
            var toothBp = Biquad(bandpass: 740 * shade, q: 1.25, rate: rate)
            var deskBp = Biquad(bandpass: 280 * shade, q: 1.45, rate: rate)
            var lp = Biquad(lowpass: 2250, q: 0.70, rate: rate)
            var grain = 0.3
            let grainRate = pole(72 * shade, rate: rate)
            let atk = layer.attack ?? dur * 0.22
            for i in 0..<n {
                let t = Double(i) / rate
                let x = rng.next()
                let tooth = abs(rng.next()) > 0.65 ? 1.0 : 0.28
                grain += (tooth - grain) * grainRate
                let y = lp.process(nibBp.process(x) * (0.42 + 0.95 * grain) + toothBp.process(x) * 0.85 + deskBp.process(x) * 0.52)
                let env = t < atk
                    ? smoothstep(t / max(1e-5, atk))
                    : pow(1 - min(1, (t - atk) / max(1e-5, dur - atk)), 1.65)
                out[i] = y * env * layer.vol
            }

        case .felt:
            var m1 = Biquad(bandpass: 145 * shade, q: 1.55, rate: rate)
            var m2 = Biquad(bandpass: 310 * shade, q: 1.25, rate: rate)
            var lp = Biquad(lowpass: 720 * shade, q: 0.70, rate: rate)
            let imp = min(0.011, dur * 0.30)
            for i in 0..<n {
                let t = Double(i) / rate
                let noise = rng.next()
                let exc: Double
                if t < imp {
                    exc = pow(sin(.pi * t / max(1e-6, imp)), 1.5) * (0.50 + 0.50 * noise)
                } else {
                    exc = noise * 0.08 * exp(-(t - imp) / 0.016)
                }
                let y = lp.process(m1.process(exc) * 2.5 + m2.process(exc) * 1.25)
                let decay = exp(-t / max(0.014, dur * 0.38))
                let tail = smoothstep((dur - t) / min(0.018, dur * 0.40))
                out[i] = y * decay * tail * layer.vol
            }
        }
        return out
    }

    /// Renders stereo `(left, right)` buffers with subtle desk width, warmth filter, DC removal, and clean zeroed tails.
    package static func renderStereo(
        duration: Double,
        layers: [Layer],
        sampleRate: Double = 44_100,
        warmthHz: Double = 2700,
        peakTarget: Double = 0.23,
        rmsLimit: Double? = nil,
        quietTail: Double = 0.016
    ) -> ([Float], [Float]) {
        guard !layers.isEmpty else { return ([], []) }
        let total = max(1, Int(ceil(duration * sampleRate)))
        var left = [Double](repeating: 0, count: total)
        var right = [Double](repeating: 0, count: total)

        for (idx, layer) in layers.enumerated() {
            let mono = renderLayer(layer, rate: sampleRate, ordinal: idx)
            let start = max(0, Int((layer.at * sampleRate).rounded()))
            let pan = max(-0.5, min(0.5, layer.pan))
            let gl = cos((pan + 1) * .pi * 0.25)
            let gr = sin((pan + 1) * .pi * 0.25)
            let haas = Int((abs(pan) * 0.0007 * sampleRate).rounded())
            let dl = pan > 0 ? haas : 0
            let dr = pan < 0 ? haas : 0
            for i in 0..<mono.count {
                let il = start + i + dl
                let ir = start + i + dr
                if il < total { left[il] += mono[i] * gl }
                if ir < total { right[ir] += mono[i] * gr }
            }
        }

        let alpha = pole(warmthHz, rate: sampleRate)
        var sL = 0.0, sR = 0.0
        for i in 0..<total {
            sL += (left[i] - sL) * alpha
            sR += (right[i] - sR) * alpha
            left[i] = sL
            right[i] = sR
        }

        var hpL = Biquad(highpass: 28, q: 0.707, rate: sampleRate)
        var hpR = Biquad(highpass: 28, q: 0.707, rate: sampleRate)
        for i in 0..<total {
            left[i] = hpL.process(left[i])
            right[i] = hpR.process(right[i])
        }

        let fadeIn = min(total / 8, Int(0.0018 * sampleRate))
        let fadeOut = min(total / 3, Int(quietTail * sampleRate))
        for i in 0..<fadeIn {
            let g = smoothstep(Double(i) / Double(max(1, fadeIn)))
            left[i] *= g
            right[i] *= g
        }
        for i in 0..<fadeOut {
            let g = smoothstep(Double(i) / Double(max(1, fadeOut)))
            let idx = total - 1 - i
            left[idx] *= g
            right[idx] *= g
        }
        // Guarantee exact silence on the final two samples.
        if total >= 2 {
            left[total - 1] = 0; right[total - 1] = 0
            left[total - 2] = 0; right[total - 2] = 0
        }

        var peak = 0.0
        var sumSq = 0.0
        for i in 0..<total {
            let l = left[i], r = right[i]
            peak = max(peak, max(abs(l), abs(r)))
            sumSq += l * l + r * r
        }
        guard peak > 1e-10 else {
            return ([Float](repeating: 0, count: total), [Float](repeating: 0, count: total))
        }
        var scale = peakTarget / peak
        if let rmsLimit {
            let rms = sqrt(sumSq / Double(max(1, total * 2)))
            if rms > 1e-10 { scale = min(scale, rmsLimit / rms) }
        }
        let outL = left.map { Float(max(-0.95, min(0.95, $0 * scale))) }
        let outR = right.map { Float(max(-0.95, min(0.95, $0 * scale))) }
        return (outL, outR)
    }

    package static func renderMono(
        duration: Double,
        layers: [Layer],
        sampleRate: Double = 22_050,
        warmthHz: Double = 2700,
        peakTarget: Double = 0.23,
        quietTail: Double = 0.016
    ) -> [Float] {
        let (l, r) = renderStereo(
            duration: duration,
            layers: layers,
            sampleRate: sampleRate,
            warmthHz: warmthHz,
            peakTarget: peakTarget,
            quietTail: quietTail
        )
        return zip(l, r).map { ($0 + $1) * 0.5 }
    }
}
