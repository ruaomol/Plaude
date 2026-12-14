import AppKit
import Metal
import MetalKit
import SwiftUI

/// Describes a discrete liquid ripple launched from a normalized point (`-1...1`) inside the orb.
struct OrbRipple: Equatable, Sendable {
    var serial: Int = 0
    var origin: CGPoint = .zero
    var strength: Float = 1
}

private struct OrbUniforms {
    var resolution: SIMD2<Float>
    var phase: Float = 0.35
    var time: Float = 1.8
    var listening: Float = 0
    var waiting: Float = 0
    var thinking: Float = 0
    var speaking: Float = 0
    var typing: Float = 0
    var error: Float = 0
    var operating: Float = 0
    var delighted: Float = 0
    var curious: Float = 0
    var sleeping: Float = 0
    var summon: Float = 0
    var level: Float = 0
    var compact: Float = 0
    var motion: Float = 1
    var recoil: Float = 0
    var glassBacking: Float = 0
    var materialization: Float = 1
    var focusTurn: Float = 0
    var micEnvelope: Float = 0
    var micBody: Float = 0
    var micAccent: Float = 0
    var micAdmission: Float = 0
    var softGlow: Float = 1
    var micWaves: SIMD4<Float> = .zero
    var micTail: SIMD2<Float> = .zero
    var pointerTilt: SIMD2<Float> = .zero
    var dragSquish: SIMD2<Float> = .zero
    var transitionBurst: Float = 0
    var waitPulse: Float = 0
    var ripple1: SIMD4<Float> = .zero
    var ripple2: SIMD4<Float> = .zero
    var orbitPhase: Float = 0
    var darkBackdrop: Float = 0
    var padding1: Float = 0
    var padding2: Float = 0
    var voice: SIMD4<Float> = .zero
}


/// One continuous open stroke, including when the nib doubles back. A graph y(x)
/// cannot form a loop. Compute the centerline once per frame for both render paths.
private extension OrbUniforms {
    typealias Point = SIMD2<Float>
    // Six joined cubic curves for the Duet thinking double-curl, in units of the paper circle radius.
    static let curls: [Point] = [
        Point(-0.69, 0.13),
        Point(-0.50, 0.14), Point(-0.29, 0.17), Point(-0.15, 0.04),
        Point(-0.01,-0.09), Point(-0.02,-0.29), Point(-0.15,-0.29),
        Point(-0.27,-0.29), Point(-0.29,-0.04), Point(-0.14, 0.04),
        Point( 0.03, 0.15), Point( 0.24, 0.14), Point( 0.36, 0.06),
        Point( 0.55,-0.03), Point( 0.53,-0.26), Point( 0.41,-0.26),
        Point( 0.25,-0.26), Point( 0.30, 0.21), Point( 0.67, 0.15)
    ]

    // Hand-drawn Claude Duet calligraphic checkmark curve for the `delighted` completion flourish.
    static let checkCurves: [Point] = [
        Point(-0.46, 0.02),
        Point(-0.34, 0.14), Point(-0.22, 0.27), Point(-0.12, 0.31),
        Point( 0.02, 0.16), Point( 0.24,-0.09), Point( 0.50,-0.32)
    ]

    static let segments = 48
    static let loopPoints: [Point] = (0...segments).map { i in
        let index = min(5, i / 8)
        let t = Float(i - index * 8) / 8, s = 1 - t
        let j = index * 3
        let a = curls[j] * (s*s*s) + curls[j+1] * (3*s*s*t)
        let b = curls[j+2] * (3*s*t*t) + curls[j+3] * (t*t*t)
        return a + b
    }

    static let checkPoints: [Point] = (0...segments).map { i in
        let u = Float(i) / Float(segments)
        let split: Float = 0.36
        if u <= split {
            let t = u / split, s = 1 - t
            return checkCurves[0]*(s*s*s) + checkCurves[1]*(3*s*s*t) + checkCurves[2]*(3*s*t*t) + checkCurves[3]*(t*t*t)
        } else {
            let t = (u - split) / (1 - split), s = 1 - t
            return checkCurves[3]*(s*s*s) + checkCurves[4]*(3*s*s*t) + checkCurves[5]*(3*s*t*t) + checkCurves[6]*(t*t*t)
        }
    }

    func encodeStroke(_ encoder: MTLRenderCommandEncoder) {
        let time = self.phase * motion
        let clock = self.time * motion
        let amp = min(1, micEnvelope + 0.28 * micAccent + 0.18 * micBody)
        let speech = min(1, level)
        let listen = min(1, listening + waiting * 0.45)
        let breath = sin(2.4 * time) * waiting + sin(clock * 1.25) * sleeping
        let turn = focusTurn * motion
        let drift = sin(turn * 1.45)
        let left = thinking * (0.94 + 0.06 * drift)
        let right = thinking * (0.94 - 0.06 * drift)
        let flourish = transitionBurst * 0.038

        // Convert discrete tap/voice onset impulses into subtle physical motion along the single ink stroke.
        let r1Age = min(1, max(0, ripple1.z))
        let r2Age = min(1, max(0, ripple2.z))
        let tapKick = (sin(.pi * r1Age) * (1 - r1Age) * ripple1.w + sin(.pi * r2Age) * (1 - r2Age) * ripple2.w) * 0.055
        let onsetWave = (micWaves.x < 1.0 ? sin(.pi * micWaves.x) * (1 - micWaves.x) * micWaves.y : 0)
            + (micWaves.z < 1.0 ? sin(.pi * micWaves.z) * (1 - micWaves.z) * micWaves.w * 0.65 : 0)

        withUnsafeTemporaryAllocation(of: SIMD4<Float>.self, capacity: Self.segments + 1) { primary in
            for i in 0...Self.segments {
                let t = Float(i) / Float(Self.segments)
                let x = 2 * t - 1
                let e = 1 - x * x
                let eSoft = pow(max(0, e), 0.72)
                let a = t + speaking * (1 - 2 * t), b = 1 - a
                let pressure = min(1, voice.x*b*b*b + 3*voice.y*a*b*b + 3*voice.z*a*a*b + voice.w*a*a*a)

                // Voice input (listening): fluid left-to-right calligraphic acoustic wave along the single line.
                let listenCarrier = sin(x * (4.2 + 1.8 * amp) - 5.2 * time)
                let listenOvertone = sin(x * (6.8 + 1.2 * micAccent) - 3.6 * time + 0.75)
                let onsetRipple = onsetWave * 0.055 * sin(5.2 * x - 6.8 * clock)
                let live = (0.095 * amp + 0.145 * pressure) * listenCarrier
                    + (0.036 * micAccent + 0.028 * micBody) * listenOvertone
                    + onsetRipple

                // Voice output (speaking): warm lyrical center-outward calligraphic cadence.
                let speakCarrier = sin((3.9 + 1.5 * speech) * x + 4.8 * time)
                let speakHarmony = sin((6.6 + 1.1 * speech) * x - 3.6 * time + 0.90)
                let reply = (0.105 * speech + 0.150 * pressure) * speakCarrier
                    + (0.042 * speech + 0.030 * pressure) * speakHarmony

                // Iconic Claude Duet resting hand-drawn S-curve across the terracotta dot.
                var wave = -0.095 * sin(3.85 * x + 0.52) - 0.018 + 0.014 * x
                // Waiting: calm living undulation poised to catch the first syllable.
                wave += waiting * (0.044 * sin(3.9 * x - 2.3 * time) - 0.010 + 0.032 * breath - wave)
                // Voice input/output + summon + transition/tap tactile impulse.
                wave += eSoft * (
                    listen * live
                    + speaking * reply
                    + 0.048 * summon * sin(3.4 * x - 3.0 * clock)
                    + flourish * sin(4.8 * x - 5.6 * clock)
                    + tapKick * sin(4.4 * x - 6.2 * r1Age)
                )
                // Operating: authentic Claude Duet `work` rhythmic calligraphic wave (single ink stroke only).
                let workWave = -0.118 * sin(5.6 * x - 4.4 * orbitPhase) + 0.034 * cos(2.8 * x - 2.2 * time)
                wave += operating * (workWave * (0.45 + 0.55 * eSoft) - wave)
                // Typing: poised cursive writing cadence sweeping left-to-right (no detached floating dots).
                let writePulse = sin(6.2 * x - 4.8 * clock) * 0.042 * e
                let step = min(1, max(0, (x - 0.14) / 0.18))
                wave += typing * (writePulse - 0.062 * step * step * (3 - 2 * step) - wave)
                // Error / Sleeping / Curious
                wave += error * (-0.105 * e * cos(2.8 * x) - 0.025 - wave)
                wave += sleeping * (0.018 * sin(2.2 * x + 0.45 * clock) + 0.024 * e - wave)
                wave += curious * (-0.125 * x + 0.038 * max(0, x) * max(0, x))

                // Signature Claude Duet double-curl cursive fold reserved cleanly for `thinking`.
                let curl = min(1, left * (1 - t) + right * t)
                var loop = Self.loopPoints[i]
                loop.x += thinking * (0.036 * drift * e)
                loop.y += e * (0.048 * sin(2.2 * time + 5.8 * t))

                // Slight horizontal recoil on error, calm span matching duet-mark.json (~0.60 of disc radius).
                let spanX: Float = 0.595 + 0.028 * operating - 0.035 * sleeping
                let pos = Point(spanX * x + recoil * 0.05 * e, wave)
                var nib = pos + curl * (loop - pos)

                // Smooth morph into the hand-drawn Claude Duet calligraphic checkmark on `delighted`.
                if delighted > 0.001 {
                    let chk = Self.checkPoints[i] + Point(0, 0.012 * sin(2.2 * time + 2.4 * t))
                    nib = nib + delighted * (chk - nib)
                }

                // Authentic calligraphic nib weight: rich center & vocal pressure, delicately tapered rounded tips.
                let tipTaper = 0.72 + 0.28 * pow(max(0, e), 0.42)
                let pressureWidth = (0.040 + 0.010 * pressure * e + 0.005 * sin(4.2 * x - 0.25) + curl * 0.003 + tapKick * 0.12) * tipTaper
                primary[i] = SIMD4(nib.x, nib.y, pressureWidth, 0)
            }
            encoder.setFragmentBytes(primary.baseAddress!, length: primary.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        }
    }
}

/// Shares the glass shader between the live surfaces and the exported icon.
private final class OrbMetalPipeline: @unchecked Sendable {
    static let shared = OrbMetalPipeline()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let livePipeline: MTLRenderPipelineState?
    let offscreenPipeline: MTLRenderPipelineState?

    private init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: Self.shaderSource, options: nil),
              let vfn = library.makeFunction(name: "orbVertex"),
              let ffn = library.makeFunction(name: "orbFragment") else {
            self.device = nil
            self.commandQueue = nil
            self.livePipeline = nil
            self.offscreenPipeline = nil
            return
        }
        self.device = dev
        self.commandQueue = queue

        func buildPipeline(format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = format
            // Premultiplied alpha output composited directly by CoreAnimation / WindowServer
            desc.colorAttachments[0].isBlendingEnabled = false
            return try? dev.makeRenderPipelineState(descriptor: desc)
        }

        self.livePipeline = buildPipeline(format: .bgra8Unorm)
        self.offscreenPipeline = buildPipeline(format: .rgba8Unorm)
    }

    private static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 resolution;
        float phase;
        float time;
        float listening;
        float waiting;
        float thinking;
        float speaking;
        float typing;
        float error;
        float operating;
        float delighted;
        float curious;
        float sleeping;
        float summon;
        float level;
        float compact;
        float motion;
        float recoil;
        float glassBacking;
        float materialization;
        float focusTurn;
        float micEnvelope;
        float micBody;
        float micAccent;
        float micAdmission;
        float softGlow;
        float4 micWaves;
        float2 micTail;
        float2 pointerTilt;
        float2 dragSquish;
        float transitionBurst;
        float waitPulse;
        float4 ripple1;
        float4 ripple2;
        float orbitPhase;
        float darkBackdrop;
        float padding1;
        float padding2;
        float4 voice;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut orbVertex(uint vid [[vertex_id]]) {
        float2 positions[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        VertexOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = positions[vid];
        return out;
    }

    // Pure Claude Duet mark: clean warm paper medallion + center terracotta orange dot
    // + ONE continuous hand-drawn black calligraphy ink line. Zero outer rings,
    // zero dual-track echo lines, and zero floating satellite beads.
    static inline float inkMask(float distance, float aa) {
        return 1.0 - smoothstep(-aa, aa, distance);
    }
    static inline float4 sampleOrb(float2 uv, constant Uniforms& u, constant float4* nib) {
        float t = u.time * u.motion;
        float phase = u.phase * u.motion;
        float amp = saturate(u.micEnvelope + 0.28 * u.micAccent + 0.18 * u.micBody);
        float speech = saturate(u.level);
        float breath = sin(2.4 * phase) * u.waiting + sin(t * 1.25) * u.sleeping;
        float tick = sin(3.8 * t) * u.typing;
        float scale = mix(0.86, 0.94, u.compact)
            + 0.028 * u.summon
            + 0.012 * breath
            + 0.010 * u.listening * amp
            + 0.012 * u.speaking * speech
            + 0.012 * u.transitionBurst;
        float2 p = uv / max(0.24, scale * (1.0 + u.dragSquish * 0.45));
        float aa = max(0.002, 1.12 / (u.resolution.y * scale));
        float r = length(p);
        float dark = u.darkBackdrop;

        // Clean tactile Claude Duet paper medallion
        float3 paperBase = mix(float3(0.988, 0.986, 0.978), float3(0.155, 0.153, 0.147), dark);
        float3 paperLight = mix(float3(0.996, 0.995, 0.990), float3(0.182, 0.178, 0.171), dark);
        float3 paperShade = mix(float3(0.964, 0.958, 0.946), float3(0.128, 0.126, 0.121), dark);
        float dome = saturate(0.55 - 0.30 * p.y - 0.16 * p.x - 0.10 * r * r);
        float3 paper = mix(paperBase, mix(paperShade, paperLight, dome), 0.55);

        float3 ink = mix(float3(0.078, 0.078, 0.075), float3(0.949, 0.941, 0.922), dark);
        float3 clay = mix(float3(0.851, 0.467, 0.341), float3(0.868, 0.486, 0.360), dark);
        float3 clayDeep = mix(float3(0.776, 0.380, 0.247), float3(0.805, 0.410, 0.282), dark);

        float diskAlpha = inkMask(r - 0.972, aa);
        // Quiet editorial hairline border (neutral ink only — never a glowing colored ring)
        float rim = inkMask(abs(r - 0.968) - max(0.005, aa * 0.55), aa);
        float3 color = mix(paper, ink, rim * mix(0.10, 0.15, dark));

        // Restrained two-layer contact + ambient elevation shadow kept cleanly inside quad bounds
        float contactShadow = exp(-max(0.0, length(p - float2(0.0, 0.045)) - 0.95) * 16.5) * mix(0.075, 0.17, dark);
        float ambientShadow = exp(-max(0.0, length(p - float2(0.0, 0.085)) - 0.92) * 8.8) * mix(0.048, 0.11, dark);
        float shadow = (contactShadow + ambientShadow) * u.softGlow * (1.0 - u.compact * 0.7);
        float opacity = diskAlpha + (1.0 - diskAlpha) * shadow;

        float2 q = p - u.pointerTilt * 0.048;
        q.y -= 0.012 - 0.030 * u.summon + 0.008 * tick;
        float turn = u.focusTurn * u.motion;
        float2 gaze = float2(cos(turn), sin(turn)) * (0.030 * u.thinking + 0.020 * u.operating);
        float2 blob = q - gaze - float2(0.048 * u.curious, -0.048 * u.curious);
        blob.x -= u.recoil * 0.038;
        float a = atan2(blob.y, blob.x);

        // Tactile spring bounce on tap/voice onset directly inside the center terracotta dot
        float r1Age = saturate(u.ripple1.z);
        float r2Age = saturate(u.ripple2.z);
        float tapPulse = (sin(3.14159 * r1Age) * (1.0 - r1Age) * u.ripple1.w
            + sin(3.14159 * r2Age) * (1.0 - r2Age) * u.ripple2.w) * 0.048;
        float onsetBounce = (u.micWaves.x < 1.0 ? sin(3.14159 * u.micWaves.x) * (1.0 - u.micWaves.x) * u.micWaves.y : 0.0) * 0.036;

        // Center terracotta orange organic dot choreography across all moods
        float thinkPulse = (0.5 + 0.5 * sin(t * 5.4)) * 0.044 * u.thinking;
        float workSquash = sin(u.orbitPhase * 3.6) * 0.048 * u.operating;
        float shape = 0.360 - 0.024 * u.waiting + thinkPulse + tapPulse
            + 0.0065 * sin(3.0 * a + 0.65 + phase * 0.9)
            + 0.0050 * cos(5.0 * a - phase * 0.8);
        shape += 0.022 * breath;
        // Listening: organic vocal core swell + directional acoustic crest (zero outer rings)
        shape += u.listening * (0.024 + 0.072 * u.micBody + 0.052 * amp + onsetBounce
            + 0.022 * (u.micAccent + amp * 0.5) * cos(3.0 * a - phase * 2.4));
        // Speaking: warm harmonic vocal bloom of the terracotta core
        shape += u.speaking * (0.026 + 0.084 * speech + 0.024 * speech * cos(5.0 * a - 1.9 * phase));
        shape += 0.020 * u.transitionBurst + 0.032 * u.waitPulse;
        shape += u.delighted * (0.040 + 0.016 * cos(3.0 * a - 1.4 * phase)) - 0.046 * u.error;
        shape += u.operating * (0.018 + 0.022 * sin(2.0 * a - 2.6 * u.orbitPhase));

        float2 dotStretch = float2(
            1.0 - 0.07 * u.sleeping + workSquash,
            1.0 + 0.28 * u.sleeping - workSquash
        );
        float radius = length(blob * dotStretch);
        float painting = inkMask(radius - shape, aa);

        // Single continuous black calligraphy ink line (zero secondary tracks or orbiting dots)
        float distance = 1.0;
        if (abs(q.x) < 0.88 && abs(q.y) < 0.68) {
            float3 last = nib[0].xyz;
            for (int j = 1; j <= 48; ++j) {
                float3 next = nib[j].xyz;
                float2 delta = next.xy - last.xy;
                float h = saturate(dot(q - last.xy, delta) / max(dot(delta, delta), 1e-8));
                float width = mix(last.z, next.z, h);
                distance = min(distance, length(q - last.xy - delta * h) - max(aa * 0.95, width));
                last = next;
            }
        }

        float stripe = inkMask(distance, aa);

        float reveal = smoothstep(0.0, 0.86, u.materialization);
        // Subtle hand-painted gouache warmth inside the terracotta clay dot
        float3 shadedClay = mix(clay, clayDeep, saturate(radius / max(0.08, shape)) * 0.20);
        color = mix(color, shadedClay, painting * reveal);
        color = mix(color, ink, stripe * reveal);
        return float4(color * diskAlpha, opacity) * smoothstep(0.0, 0.44, u.materialization);
    }

    fragment float4 orbFragment(VertexOut in [[stage_in]], constant Uniforms& u [[buffer(0)]], constant float4* nib [[buffer(1)]]) {
        float2 res = max(u.resolution, float2(1.0));
        float aspect = res.x / res.y;
        float2 baseUV = in.uv * float2(aspect, -1.0);
        // Pixel step in normalized [-1, 1] UV coordinates
        float2 pxStep = float2(2.0 * aspect / res.x, 2.0 / res.y);

        // 4x Rotated-Grid Supersampling (RGSS) for sub-pixel silky-smooth sphere circumference
        const float2 offsets[4] = {
            float2(-0.125, -0.375),
            float2( 0.375, -0.125),
            float2(-0.375,  0.125),
            float2( 0.125,  0.375)
        };

        float4 accum = float4(0.0);
        for (int i = 0; i < 4; ++i) {
            accum += sampleOrb(baseUV + offsets[i] * pxStep, u, nib);
        }
        return accum * 0.25;
    }
    """#
}

/// The microphone envelope, slower vocal body and onset waves drive separate optical properties.
struct OrbInputMotion {
    private(set) var envelope: Float = 0
    private(set) var body: Float = 0
    private(set) var accent: Float = 0
    private(set) var admission: Float = 0

    private var latestWave: SIMD2<Float> = SIMD2(1.4, 0)
    private var previousWave: SIMD2<Float> = SIMD2(1.4, 0)
    private(set) var tail: SIMD2<Float> = SIMD2(1.4, 0)
    private var previousEnvelope: Float = 0
    private var previousAccent: Float = 0
    private var sinceWave: Float = 1

    var waves: SIMD4<Float> { SIMD4(latestWave.x, latestWave.y, previousWave.x, previousWave.y) }

    mutating func advance(_ input: PiriLevels.Snapshot, isListening: Bool, dt: Float) {
        let targetEnvelope = isListening ? input.input : 0
        let targetBody = isListening ? input.inputBody : 0
        let targetAccent = isListening ? input.inputAccent : 0
        // Capture already shapes the envelopes. This small step covers the gap between its callbacks.
        envelope += (targetEnvelope - envelope) * (1 - exp(-dt * 72))
        body += (targetBody - body) * (1 - exp(-dt * 48))
        accent += (targetAccent - accent) * (1 - exp(-dt * 64))
        // Listening starts as soon as the mic does, independent of the visual mood handoff.
        let targetAdmission: Float = isListening ? 1 : 0
        admission += (targetAdmission - admission) * (1 - exp(-dt * (isListening ? 64 : 20)))

        let waveStep = dt / 0.29
        latestWave = Self.propagating(latestWave, by: waveStep)
        previousWave = Self.propagating(previousWave, by: waveStep)
        tail = Self.propagating(tail, by: waveStep)
        sinceWave += dt

        let onset = targetAccent - previousAccent
        let rise = targetEnvelope - previousEnvelope
        if sinceWave >= 0.13, targetEnvelope > 0.09,
           (targetAccent > 0.11 && onset > 0.027 || rise > 0.12) {
            tail = previousWave
            previousWave = latestWave
            latestWave = SIMD2(0, min(1, max(targetAccent * 1.28, rise * 2.8)))
            sinceWave = 0
        }
        previousEnvelope = targetEnvelope
        previousAccent = targetAccent
    }

    private static func propagating(_ wave: SIMD2<Float>, by step: Float) -> SIMD2<Float> {
        let progress = wave.x + step
        return progress >= 1.33 ? SIMD2(1.4, 0) : SIMD2(progress, wave.y)
    }
}

private struct OrbAppearance: Equatable {
    let mood: SiriOrb.Mood
    let softGlow: Bool
    let staticLevel: Float
    let summonSerial: Int
    let waitPulseSerial: Int
    let ripple: OrbRipple?
    let pointerTilt: CGPoint
    let dragSquish: CGSize
    let compact: Bool
    let pausesMotion: Bool
    let hasGlassBacking: Bool
    let isDarkBackdrop: Bool
    let materialization: Float
    let motionRate: Float
}

/// Delayed envelopes at four points on the ink line. Time-based smoothing
/// keeps syllables legible at both 60 Hz and 120 Hz without retaining audio.
struct OrbVoiceStroke {
    private(set) var pressure: SIMD4<Float> = .zero

    mutating func advance(input: Float, output: Float, dt: Float) {
        let drive = max(input, output)
        let lag = 1 - exp(-dt * 24)
        pressure.x += (drive - pressure.x) * (1 - exp(-dt * 65))
        pressure.y += (pressure.x - pressure.y) * lag
        pressure.z += (pressure.y - pressure.z) * lag
        pressure.w += (pressure.z - pressure.w) * lag
    }
}

/// Animates the material in place, so changes of state never replace the drawable.
@MainActor
private final class OrbMetalHostView: MTKView, MTKViewDelegate {
    var levels: PiriLevels?

    private var orbAppearance: OrbAppearance?
    private var renderUntil: CFTimeInterval = 0
    private var lastTimestamp: CFTimeInterval?
    private var integratedPhase: Float = 0.35
    private var elapsedTime: Float = 1.8
    private var velocity: Float = 0
    private var focusTurn: Float = 0
    private var focusVelocity: Float = 0
    private var orbitPhase: Float = 0
    private var orbitVelocity: Float = 0
    private var weightsPrimary: SIMD8<Float> = .zero
    private var weightsPrimaryVelocity: SIMD8<Float> = .zero
    private var weightsExtra: SIMD4<Float> = .zero
    private var weightsExtraVelocity: SIMD4<Float> = .zero
    private var smoothLevel: Float = 0
    private var inputMotion = OrbInputMotion()
    private var stroke = OrbVoiceStroke()
    private var glassBacking: Float = 0
    private var smoothDarkBackdrop: Float = 0
    private var smoothSoftGlow: Float = 1
    private var smoothTilt: SIMD2<Float> = .zero
    private var smoothSquish: SIMD2<Float> = .zero
    private var summonAge: Float = 1
    private var summon: Float = 0
    private var recoilAge: Float = 1
    private var recoil: Float = 0
    private var transitionAge: Float = 1
    private var transitionBurst: Float = 0
    private var waitPulseAge: Float = 1
    private var waitPulse: Float = 0
    private var ripple1 = SIMD4<Float>(0, 0, 1.2, 0)
    private var ripple2 = SIMD4<Float>(0, 0, 1.2, 0)
    private var waitObserver: NSObjectProtocol?

    init() {
        let pipe = OrbMetalPipeline.shared
        super.init(frame: .zero, device: pipe.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        preferredFramesPerSecond = 60
        enableSetNeedsDisplay = true
        isPaused = true
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        delegate = self

        waitObserver = NotificationCenter.default.addObserver(
            forName: PiriWaitingCueSound.pulseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerWaitPulse()
            }
        }
    }

    deinit {
        if let waitObserver {
            NotificationCenter.default.removeObserver(waitObserver)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scale = window?.backingScaleFactor {
            layer?.contentsScale = scale
        }
        updateDisplayLink()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func triggerWaitPulse() {
        guard let appearance = orbAppearance, !appearance.pausesMotion, !appearance.compact else { return }
        waitPulseAge = 0
        renderUntil = max(renderUntil, CACurrentMediaTime() + 1.25)
        updateDisplayLink()
    }

    private func launchRipple(_ ripple: OrbRipple) {
        let clampedX = Float(min(0.88, max(-0.88, ripple.origin.x)))
        let clampedY = Float(min(0.88, max(-0.88, ripple.origin.y)))
        let strength = min(1.3, max(0.2, ripple.strength))
        ripple2 = ripple1
        ripple1 = SIMD4(clampedX, clampedY, 0.001, strength)
        renderUntil = max(renderUntil, CACurrentMediaTime() + 0.95)
    }

    func configure(_ newAppearance: OrbAppearance) {
        let previous = orbAppearance
        guard newAppearance != previous else { return }
        orbAppearance = newAppearance
        if previous?.compact != newAppearance.compact {
            preferredFramesPerSecond = newAppearance.compact ? 30 : 60
        }

        if previous == nil || newAppearance.pausesMotion {
            weightsPrimary = newAppearance.mood.primaryWeights
            weightsPrimaryVelocity = .zero
            weightsExtra = newAppearance.mood.extraWeights
            weightsExtraVelocity = .zero
            smoothLevel = newAppearance.pausesMotion || levels != nil ? 0 : newAppearance.staticLevel
            stroke = OrbVoiceStroke()
            velocity = 0
            glassBacking = newAppearance.hasGlassBacking ? 1 : 0
            smoothDarkBackdrop = newAppearance.isDarkBackdrop ? 1 : 0
            smoothSoftGlow = newAppearance.softGlow ? 1 : 0
            smoothTilt = .zero
            smoothSquish = .zero
        }
        if !newAppearance.pausesMotion && newAppearance.summonSerial != (previous?.summonSerial ?? 0) {
            summonAge = 0
            renderUntil = max(renderUntil, CACurrentMediaTime() + 0.78)
        }
        if !newAppearance.pausesMotion && newAppearance.waitPulseSerial != (previous?.waitPulseSerial ?? 0) {
            waitPulseAge = 0
            renderUntil = max(renderUntil, CACurrentMediaTime() + 1.25)
        }
        if !newAppearance.pausesMotion, let rip = newAppearance.ripple, rip != previous?.ripple, rip.serial > 0 {
            launchRipple(rip)
        }
        if newAppearance.pausesMotion {
            inputMotion = OrbInputMotion()
            integratedPhase = 0.35
            elapsedTime = 1.8
            focusTurn = 0
            focusVelocity = 0
            orbitPhase = 0
            orbitVelocity = 0
            summonAge = 1
            summon = 0
            recoilAge = 1
            recoil = 0
            transitionAge = 1
            transitionBurst = 0
            waitPulseAge = 1
            waitPulse = 0
            ripple1 = SIMD4(0, 0, 1.2, 0)
            ripple2 = SIMD4(0, 0, 1.2, 0)
        }

        if let previous {
            let moodChanged = previous.mood != newAppearance.mood
            let glowChanged = previous.softGlow != newAppearance.softGlow
            let geometryChanged = previous.pointerTilt != newAppearance.pointerTilt
                || previous.dragSquish != newAppearance.dragSquish
                || previous.hasGlassBacking != newAppearance.hasGlassBacking
                || previous.isDarkBackdrop != newAppearance.isDarkBackdrop
            if moodChanged || glowChanged || geometryChanged {
                renderUntil = max(renderUntil, CACurrentMediaTime() + (moodChanged ? 0.85 : 0.65))
            }
            if !newAppearance.pausesMotion, moodChanged {
                transitionAge = 0
                if newAppearance.mood == .failed, previous.mood != .failed {
                    recoilAge = 0
                }
            }
        }
        updateDisplayLink()
    }

    private func updateDisplayLink() {
        guard let appearance = orbAppearance else { return }
        let hasLiveInteraction = abs(appearance.pointerTilt.x) > 0.001
            || abs(appearance.pointerTilt.y) > 0.001
            || abs(appearance.dragSquish.width) > 0.001
            || abs(appearance.dragSquish.height) > 0.001
        let hasActiveTransient = ripple1.z < 1.0 || ripple2.z < 1.0 || waitPulseAge < 1.0 || transitionAge < 1.0 || summonAge < 1.0
        let animates = window != nil && !appearance.pausesMotion
            && (appearance.mood.animates || hasLiveInteraction || hasActiveTransient || CACurrentMediaTime() < renderUntil)
        if isPaused == animates {
            isPaused = !animates
            enableSetNeedsDisplay = !animates
            lastTimestamp = nil
        }
        if !animates, window != nil { needsDisplay = true }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if isPaused { needsDisplay = true }
    }

    func draw(in view: MTKView) {
        let pipe = OrbMetalPipeline.shared
        guard let appearance = orbAppearance,
              let pipeline = pipe.livePipeline,
              let queue = pipe.commandQueue,
              let drawable = currentDrawable,
              let rpd = currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let now = CACurrentMediaTime()
        let dt = Float(min(0.067, max(0, now - (lastTimestamp ?? now))))
        lastTimestamp = now
        if !appearance.pausesMotion { advance(appearance, dt: dt) }

        var uniforms = uniforms(for: drawableSize, appearance: appearance)

        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 0)
        uniforms.encodeStroke(enc)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        cmd.present(drawable)
        cmd.commit()

        let settledTransients = ripple1.z >= 1.0 && ripple2.z >= 1.0 && waitPulseAge >= 1.0 && transitionAge >= 1.0 && summonAge >= 1.0
        let hasLiveInteraction = abs(appearance.pointerTilt.x) > 0.001 || abs(appearance.pointerTilt.y) > 0.001
            || abs(appearance.dragSquish.width) > 0.001 || abs(appearance.dragSquish.height) > 0.001
        if !isPaused, !appearance.mood.animates, !hasLiveInteraction, settledTransients, now >= renderUntil {
            isPaused = true
            enableSetNeedsDisplay = true
            lastTimestamp = nil
        }
    }

    private func uniforms(for size: CGSize, appearance: OrbAppearance) -> OrbUniforms {
        OrbUniforms(
            resolution: SIMD2<Float>(Float(size.width), Float(size.height)),
            phase: integratedPhase,
            time: elapsedTime,
            listening: weightsPrimary[0],
            waiting: weightsPrimary[1],
            thinking: weightsPrimary[2],
            speaking: weightsPrimary[3],
            typing: weightsPrimary[4],
            error: weightsPrimary[5],
            operating: weightsExtra[0],
            delighted: weightsExtra[1],
            curious: weightsExtra[2],
            sleeping: weightsExtra[3],
            summon: summon,
            level: smoothLevel,
            compact: appearance.compact ? 1 : 0,
            motion: appearance.pausesMotion ? 0 : 1,
            recoil: recoil,
            glassBacking: glassBacking,
            materialization: appearance.materialization,
            focusTurn: focusTurn,
            micEnvelope: inputMotion.envelope,
            micBody: inputMotion.body,
            micAccent: inputMotion.accent,
            micAdmission: inputMotion.admission,
            softGlow: smoothSoftGlow,
            micWaves: inputMotion.waves,
            micTail: inputMotion.tail,
            pointerTilt: smoothTilt,
            dragSquish: smoothSquish,
            transitionBurst: transitionBurst,
            waitPulse: waitPulse,
            ripple1: ripple1,
            ripple2: ripple2,
            orbitPhase: orbitPhase,
            darkBackdrop: smoothDarkBackdrop,
            voice: appearance.pausesMotion ? .zero : stroke.pressure
        )
    }

    private func advance(_ appearance: OrbAppearance, dt: Float) {
        let mood = appearance.mood
        // Sculptural critically damped spring keeps mood morphs fluid, organic, and interruptible.
        let frequency: Float = 9.6
        let decay = exp(-frequency * dt)

        let targetPrimary = mood.primaryWeights
        let dispPrimary = weightsPrimary - targetPrimary
        let tangPrimary = weightsPrimaryVelocity + dispPrimary * frequency
        weightsPrimary = targetPrimary + (dispPrimary + tangPrimary * dt) * decay
        weightsPrimaryVelocity = (weightsPrimaryVelocity - tangPrimary * (frequency * dt)) * decay

        let targetExtra = mood.extraWeights
        let dispExtra = weightsExtra - targetExtra
        let tangExtra = weightsExtraVelocity + dispExtra * frequency
        weightsExtra = targetExtra + (dispExtra + tangExtra * dt) * decay
        weightsExtraVelocity = (weightsExtraVelocity - tangExtra * (frequency * dt)) * decay

        elapsedTime += dt * appearance.motionRate

        let fallback = appearance.staticLevel
        let audio = levels?.snapshot ?? PiriLevels.Snapshot(input: fallback, inputBody: fallback, output: fallback)
        inputMotion.advance(audio, isListening: mood == .waiting || mood == .listening, dt: dt)
        let speech = weightsPrimary[3] * audio.output
        stroke.advance(input: inputMotion.envelope, output: speech, dt: dt)
        let targetLevel = min(1, speech)
        let attack: Float = targetLevel > smoothLevel ? 48 : 20
        smoothLevel += (targetLevel - smoothLevel) * (1.0 - exp(-dt * attack))

        let backing: Float = appearance.hasGlassBacking ? 1 : 0
        glassBacking += (backing - glassBacking) * (1.0 - exp(-dt * 10))
        let darkTarget: Float = appearance.isDarkBackdrop ? 1 : 0
        smoothDarkBackdrop += (darkTarget - smoothDarkBackdrop) * (1.0 - exp(-dt * 9))
        let softGlow: Float = appearance.softGlow ? 1 : 0
        smoothSoftGlow += (softGlow - smoothSoftGlow) * (1.0 - exp(-dt * 10))

        let targetTilt = SIMD2<Float>(Float(appearance.pointerTilt.x), Float(appearance.pointerTilt.y))
        smoothTilt += (targetTilt - smoothTilt) * (1.0 - exp(-dt * 14))
        let targetSquish = SIMD2<Float>(Float(appearance.dragSquish.width), Float(appearance.dragSquish.height))
        smoothSquish += (targetSquish - smoothSquish) * (1.0 - exp(-dt * 18))

        // Integrating blended velocity keeps all optical motion continuous across mood handoffs.
        let speed = 0.18 + 0.80 * weightsPrimary[0] + 0.32 * weightsPrimary[1] + 0.51 * weightsPrimary[2]
                  + 0.73 * weightsPrimary[3] + 0.18 * weightsPrimary[4] + 0.08 * weightsPrimary[5]
                  + 0.58 * weightsExtra[0] + 0.92 * weightsExtra[1] + 0.42 * weightsExtra[2] + 0.12 * weightsExtra[3]
                  + inputMotion.envelope * (0.94 * weightsPrimary[0] + 0.54 * weightsPrimary[1])
                  + smoothLevel * 0.98 * weightsPrimary[3]
                  + transitionBurst * 0.65
        velocity += (speed - velocity) * (1.0 - exp(-dt * 6))
        integratedPhase += dt * velocity * appearance.motionRate

        // Keep accumulating shared focus turn after weights change so it eases out in place.
        let focusSpeed = appearance.compact ? 0 : max(0, weightsPrimary[2]) * (2.05 + 0.74 * sin(2.2 * focusTurn + 0.48))
        focusVelocity += (focusSpeed - focusVelocity) * (1.0 - exp(-dt * 7))
        focusTurn += dt * focusVelocity

        // Smooth orbital rotation for active operations and delighted blooms.
        let targetOrbit = appearance.compact ? 0 : max(0, weightsExtra[0]) * 1.45 + max(0, weightsExtra[1]) * 1.85 + max(0, weightsPrimary[2]) * 0.65
        orbitVelocity += (targetOrbit - orbitVelocity) * (1.0 - exp(-dt * 5.5))
        orbitPhase += dt * orbitVelocity * appearance.motionRate

        summonAge = min(1, summonAge + dt / 0.67)
        summon = sin(.pi * summonAge) * (1.0 - summonAge) * 1.75

        recoilAge = min(1, recoilAge + dt / 0.46)
        recoil = sin(2 * .pi * recoilAge) * (1.0 - recoilAge) * (1.0 - recoilAge)

        transitionAge = min(1, transitionAge + dt / 0.62)
        transitionBurst = sin(.pi * transitionAge) * (1.0 - transitionAge) * 1.45

        waitPulseAge = min(1, waitPulseAge + dt / 1.15)
        waitPulse = sin(.pi * waitPulseAge) * pow(1.0 - waitPulseAge * 0.45, 1.3)

        if ripple1.z < 1.0 {
            ripple1.z = min(1.05, ripple1.z + dt / 0.82)
            if ripple1.z >= 1.0 { ripple1.w = 0 }
        }
        if ripple2.z < 1.0 {
            ripple2.z = min(1.05, ripple2.z + dt / 0.82)
            if ripple2.z >= 1.0 { ripple2.w = 0 }
        }
    }
}

/// Piri's refractive glass orb, shared by the panel, menu bar and settings.
struct SiriOrb: View {
    enum Mood: String, CaseIterable, Identifiable, Equatable {
        case resting
        case waiting
        case typing
        case listening
        case thinking
        case operating
        case speaking
        case delighted
        case curious
        case sleeping
        case failed

        var id: String { rawValue }

        init(phase: PiriPhase, heardSpeech: Bool, operating: Bool = false) {
            switch phase {
            case .dormant, .idle: self = .resting
            case .listening: self = heardSpeech ? .listening : .waiting
            case .typing: self = .typing
            case .thinking: self = operating ? .operating : .thinking
            case .responding: self = .speaking
            case .error: self = .failed
            }
        }

        var title: String {
            switch self {
            case .resting: "静谧"
            case .waiting: "待命"
            case .typing: "键入"
            case .listening: "聆听"
            case .thinking: "思考"
            case .operating: "执行中"
            case .speaking: "播报"
            case .delighted: "绽放"
            case .curious: "感知"
            case .sleeping: "轻息"
            case .failed: "柔和提示"
            }
        }

        var symbol: String {
            switch self {
            case .resting: "circle"
            case .waiting: "waveform.path"
            case .typing: "keyboard"
            case .listening: "waveform"
            case .thinking: "sparkles"
            case .operating: "circle.dotted"
            case .speaking: "speaker.wave.2"
            case .delighted: "sun.max"
            case .curious: "eye"
            case .sleeping: "moon.stars"
            case .failed: "exclamationmark.circle"
            }
        }

        fileprivate var primaryWeights: SIMD8<Float> {
            switch self {
            case .listening: SIMD8(1, 0, 0, 0, 0, 0, 0, 0)
            case .waiting: SIMD8(0, 1, 0, 0, 0, 0, 0, 0)
            case .thinking: SIMD8(0, 0, 1, 0, 0, 0, 0, 0)
            case .speaking: SIMD8(0, 0, 0, 1, 0, 0, 0, 0)
            case .typing: SIMD8(0, 0, 0, 0, 1, 0, 0, 0)
            case .failed: SIMD8(0, 0, 0, 0, 0, 1, 0, 0)
            case .resting, .operating, .delighted, .curious, .sleeping: .zero
            }
        }

        fileprivate var extraWeights: SIMD4<Float> {
            switch self {
            case .operating: SIMD4(1, 0, 0, 0)
            case .delighted: SIMD4(0, 1, 0, 0)
            case .curious: SIMD4(0, 0, 1, 0)
            case .sleeping: SIMD4(0, 0, 0, 1)
            default: .zero
            }
        }

        fileprivate var animates: Bool { self != .resting && self != .failed }
    }

    @CuetReducedMotion private var reduceMotion
    var mood: Mood
    var softGlow: Bool = true
    var levels: PiriLevels? = nil
    var staticLevel: Float = 0.18
    var size: CGFloat = 64
    var summonSerial: Int = 0
    var waitPulseSerial: Int = 0
    var ripple: OrbRipple? = nil
    var pointerTilt: CGPoint = .zero
    var dragSquish: CGSize = .zero
    var paused: Bool = false
    var compact: Bool = false
    var hasGlassBacking: Bool = false
    var isDarkBackdrop: Bool = false
    var materialization: Float = 1
    var motionRate: Float = 1

    @ViewState private var artwork: DuetMarkArt?
    @ViewState private var began = Date.now

    private var clip: DuetMarkArt.Clip? {
        switch mood {
        case .typing: .write
        case .thinking, .operating: .work
        case .delighted: .done
        case .resting, .waiting, .sleeping, .curious: .idle
        case .listening, .speaking, .failed: nil
        }
    }

    var body: some View {
        ZStack {
            if let artwork, let clip {
                mark(artwork, clip: clip)
            } else {
                // Only the live audio renderer consumes the meter. Do not keep a
                // second Metal display link alive underneath a paper medallion.
                Live(orb: self)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: artwork != nil && clip != nil)
        .onChange(of: clip) { _, _ in began = .now }
        .task {
            guard let art = try? await DuetMarkArt.shared.value, !Task.isCancelled else { return }
            artwork = art
        }
    }

    private func mark(_ art: DuetMarkArt, clip: DuetMarkArt.Clip) -> some View {
        let still = paused || reduceMotion || mood == .sleeping
        let interval = DuetMarkArt.interval / max(0.6, Double(motionRate))
        let palette = CuetPalette.resolve(isDark: isDarkBackdrop)
        let diameter = size * (compact || size < 24 ? 0.914 : 0.836)
        return Circle()
            .fill(palette.raised)
            .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.6))
            .shadow(color: .black.opacity(softGlow ? 0.085 : 0), radius: diameter * 0.075, y: 1.5)
            .overlay {
                TimelineView(.animation(minimumInterval: interval, paused: still)) { tick in
                    let step = still ? 0 : max(0, Int(tick.date.timeIntervalSince(began) / interval))
                    let count = art.frames[.done]?.count ?? 0
                    let frame = still ? art.frame(.idle, step: 0)
                        : clip == .done && step >= count ? art.frame(.idle, step: step - count)
                        : art.frame(clip, step: step)
                    Canvas { context, bounds in
                        context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
                        context.scaleBy(x: diameter / 80, y: diameter / 80)
                        context.fill(frame.shape, with: .color(palette.clay))
                        context.fill(frame.ink, with: .color(palette.ink))
                    }
                    .offset(x: still ? 0 : pointerTilt.x * diameter * 0.024,
                            y: still ? 0 : pointerTilt.y * diameter * 0.024)
                }
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(x: still ? 1 : 1 + dragSquish.width * 0.45,
                         y: still ? 1 : 1 + dragSquish.height * 0.45)
            .opacity(Double(max(0, min(1, materialization))))
    }

    private struct Live: NSViewRepresentable {
        let orb: SiriOrb
        func makeNSView(context: Context) -> NSView {
            guard OrbMetalPipeline.shared.livePipeline != nil else {
                let fallback = OrbFallbackView()
                fallback.imageScaling = .scaleProportionallyUpOrDown
                updateNSView(fallback, context: context)
                return fallback
            }
            let host = OrbMetalHostView()
            updateNSView(host, context: context)
            return host
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            orb.updateLiveView(nsView)
        }
    }

    private func updateLiveView(_ nsView: NSView) {
        if let host = nsView as? OrbMetalHostView {
            host.levels = levels
            host.configure(OrbAppearance(
                mood: mood,
                softGlow: softGlow,
                staticLevel: staticLevel,
                summonSerial: summonSerial,
                waitPulseSerial: waitPulseSerial,
                ripple: ripple,
                pointerTilt: reduceMotion ? .zero : pointerTilt,
                dragSquish: reduceMotion ? .zero : dragSquish,
                compact: compact || size < 24,
                pausesMotion: paused || reduceMotion,
                hasGlassBacking: hasGlassBacking,
                isDarkBackdrop: isDarkBackdrop,
                materialization: materialization,
                motionRate: motionRate
            ))
        } else if let fallback = nsView as? OrbFallbackView {
            fallback.update(mood: mood, size: size)
            fallback.alphaValue = CGFloat(min(1, max(0, materialization)))
        }
    }

    /// Rasterizes the shared glass material for the app icon and menu bar fallback.
    @MainActor
    static func proof(_ mood: Mood, phase: Float, dark: Bool, amplitude: Float = 0.68, stroke: OrbVoiceStroke? = nil) -> NSImage? {
        let p = mood.primaryWeights, e = mood.extraWeights
        let w1 = (phase * 0.72).truncatingRemainder(dividingBy: 1.0)
        let w2 = ((phase * 0.72) + 0.48).truncatingRemainder(dividingBy: 1.0)
        let waves = mood == .listening ? SIMD4<Float>(w1, amplitude, w2, amplitude * 0.65) : SIMD4<Float>(1.4, 0, 1.4, 0)
        return renderImage(pointSize: 156, material: OrbUniforms(
            resolution: .zero, phase: phase, time: phase, listening: p[0], waiting: p[1],
            thinking: p[2], speaking: p[3], typing: p[4], error: p[5],
            operating: e[0], delighted: e[1], curious: e[2], sleeping: e[3],
            level: amplitude, focusTurn: phase, micEnvelope: amplitude,
            micBody: amplitude * 0.85, micAccent: amplitude * 0.65,
            micWaves: waves, orbitPhase: phase, darkBackdrop: dark ? 1 : 0,
            voice: stroke?.pressure ?? SIMD4(repeating: mood == .listening || mood == .speaking ? amplitude : 0)))
    }

    @MainActor
    static func renderIconImage(pointSize: CGFloat = 512, compact: Bool = false) -> NSImage? {
        renderImage(pointSize: pointSize, material: OrbUniforms(
            resolution: .zero,
            compact: compact ? 1 : 0,
            motion: 0
        ))
    }

    @MainActor
    static func renderMenuBarImage(pointSize: CGFloat, scale: Int, active: Bool) -> NSImage? {
        renderImage(pointSize: pointSize, scale: CGFloat(scale), material: OrbUniforms(
            resolution: .zero,
            phase: active ? 1.48 : 0.35,
            listening: active ? 0.38 : 0,
            summon: active ? 0.40 : 0,
            compact: 1,
            motion: 0
        ))
    }

    /// Samples the live listening shader from a driven microphone envelope.
    @MainActor
    static func renderVoiceSample(pointSize: CGFloat, motion: OrbInputMotion, waiting: Bool = false) -> NSImage? {
        renderImage(pointSize: pointSize, material: OrbUniforms(
            resolution: .zero,
            listening: waiting ? 0 : 1,
            waiting: waiting ? 1 : 0,
            micEnvelope: motion.envelope,
            micBody: motion.body,
            micAccent: motion.accent,
            micAdmission: motion.admission,
            micWaves: motion.waves,
            micTail: motion.tail
        ))
    }

    @MainActor
    private static func renderImage(pointSize: CGFloat, scale: CGFloat = 2, material: OrbUniforms) -> NSImage? {
        let pipe = OrbMetalPipeline.shared
        guard let dev = pipe.device,
              let queue = pipe.commandQueue,
              let pipeline = pipe.offscreenPipeline else { return nil }

        let px = max(1, Int((pointSize * scale).rounded()))
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: px,
            height: px,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let texture = dev.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer() else { return nil }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return nil }
        var uniforms = material
        uniforms.resolution = SIMD2(Float(px), Float(px))
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 0)
        uniforms.encodeStroke(enc)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return nil }

        let rowBytes = px * 4
        var raw = [UInt8](repeating: 0, count: rowBytes * px)
        texture.getBytes(&raw, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, px, px), mipmapLevel: 0)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(raw) as CFData),
              let cgImage = CGImage(
                width: px,
                height: px,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: rowBytes,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }

        return NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
    }
}

extension PiriEarcon {
    /// Expressive orb mood paired with each earcon for audio-visual studio previews.
    var pairedMood: SiriOrb.Mood {
        switch self {
        case .launchIntro: .delighted
        case .begin, .wakeWord, .dictationStart: .listening
        case .voiceHeard, .waiting: .thinking
        case .operationWait, .toolStep: .operating
        case .confirm, .modeSwitch, .panelExpand, .attach, .dictationStop, .messageTap, .settingTick: .typing
        case .handoff: .operating
        case .ready, .messageAppear, .firstInk: .speaking
        case .actionDone, .celebrate, .copy, .orbHover, .orbTouch, .orbSpring: .delighted
        case .cancel, .panelCollapse, .interrupt: .waiting
        case .failure: .failed
        }
    }
}

private final class OrbFallbackView: NSImageView {
    private var mood: SiriOrb.Mood?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(mood: SiriOrb.Mood, size: CGFloat) {
        guard self.mood != mood || image?.size.width != size else { return }
        self.mood = mood
        image = NSImage(size: NSSize(width: size, height: size), flipped: false) { frame in
            let shape = NSBezierPath(ovalIn: frame.insetBy(dx: size * 0.08, dy: size * 0.08))
            NSColor(calibratedWhite: 0.987, alpha: 1).setFill()
            shape.fill()
            NSColor(red: 0.851, green: 0.467, blue: 0.341, alpha: 1).setFill()
            NSBezierPath(ovalIn: frame.insetBy(dx: size * 0.34, dy: size * 0.34)).fill()
            NSColor.black.setStroke()
            let line = NSBezierPath()
            line.move(to: CGPoint(x: size * 0.25, y: size * 0.48))
            line.curve(to: CGPoint(x: size * 0.75, y: size * 0.5),
                       controlPoint1: CGPoint(x: size * 0.42, y: size * 0.35),
                       controlPoint2: CGPoint(x: size * 0.53, y: size * 0.66))
            line.lineCapStyle = .round
            line.lineWidth = max(1, size * 0.035)
            line.stroke()
            NSColor.black.withAlphaComponent(0.12).setStroke()
            shape.lineWidth = 1.2
            shape.stroke()
            return true
        }
    }
}
