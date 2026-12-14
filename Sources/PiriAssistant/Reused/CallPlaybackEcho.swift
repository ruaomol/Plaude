import AVFAudio
import Accelerate
import Foundation

/// Subtract the part of the microphone signal that matches our rendered audio.
/// The reference stays in memory and is indexed by the two Core Audio host clocks.
final class CallPlaybackEcho: @unchecked Sendable {
    private struct Rendered {
        let start: Double
        let rate: Double
        let samples: [Float]
        var end: Double { start + Double(samples.count) / rate }
    }

    private let lock = NSLock()
    private var rendered: [Rendered] = []
    private var paths: [Int: Matcher.Path] = [:]
    private var tentative: [Int: Matcher.Path] = [:]
    private var roomFloor: [Int: Float] = [:]
    private static let maximumDelay = 0.48

    func record(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard time.isHostTimeValid, buffer.frameLength > 0, let data = buffer.floatChannelData else { return }
        let count = vDSP_Length(buffer.frameLength)
        var peak: Float = 0
        vDSP_maxmgv(data[0], 1, &peak, count)
        let start = AVAudioTime.seconds(forHostTime: time.hostTime)
        let clip =
            peak > 0.0001
            ? Rendered(
                start: start, rate: buffer.format.sampleRate,
                samples: Array(UnsafeBufferPointer(start: data[0], count: Int(count))))
            : nil
        lock.lock()
        rendered.removeAll { $0.end < start - Self.maximumDelay - 0.18 }
        if let clip { rendered.append(clip) }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        rendered.removeAll()
        paths.removeAll()
        tentative.removeAll()
        roomFloor.removeAll()
        lock.unlock()
    }

    func filter(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) -> AVAudioPCMBuffer {
        guard time.isHostTimeValid, let input = buffer.floatChannelData,
            !buffer.format.isInterleaved, buffer.frameLength > 0
        else { return buffer }
        let rate = buffer.format.sampleRate
        let count = Int(buffer.frameLength)
        guard rate >= 8_000 else { return buffer }
        let start = AVAudioTime.seconds(forHostTime: time.hostTime)
        let history = Int(Self.maximumDelay * rate)
        let origin = start - Double(history) / rate
        let end = start + Double(count) / rate
        lock.lock()
        let clips = rendered.filter { $0.start < end && $0.end > origin }
        var paths = self.paths
        var tentative = self.tentative
        var roomFloor = self.roomFloor
        lock.unlock()
        let channels = Int(buffer.format.channelCount)
        guard !clips.isEmpty else {
            for channel in 0..<channels {
                let level = Self.level(input[channel], count: count)
                if level <= 0.001 {
                    let prior = roomFloor[channel] ?? level
                    roomFloor[channel] = prior * 0.85 + level * 0.15
                }
            }
            lock.lock()
            self.roomFloor = roomFloor
            lock.unlock()
            return buffer
        }

        var reference = [Float](repeating: 0, count: history + count)
        for clip in clips {
            let first = max(0, Int(((clip.start - origin) * rate).rounded(.up)))
            let limit = min(reference.count, Int(((clip.end - origin) * rate).rounded(.up)))
            guard first < limit else { continue }
            for index in first..<limit {
                let coordinate = max(0, (origin + Double(index) / rate - clip.start) * clip.rate)
                let left = min(clip.samples.count - 1, Int(coordinate))
                let right = min(clip.samples.count - 1, left + 1)
                let fraction = Float(coordinate - Double(left))
                reference[index] = clip.samples[left] + (clip.samples[right] - clip.samples[left]) * fraction
            }
        }
        let stride = max(1, Int(rate / 6_000))
        let match = Matcher(reference: reference, stride: stride, count: count)
        var filtered: AVAudioPCMBuffer?
        for channel in 0..<channels {
            let samples = UnsafeBufferPointer(start: input[channel], count: count)
            // Learn a physical path only from consecutive, near-identical
            // matches. A similar-sounding syllable does not set the delay.
            var residual = paths[channel].flatMap { match.subtract($0, from: samples) }
            if residual == nil || match.needsCalibration(residual, against: samples) {
                let next = match.calibrate(samples)
                if let next,
                    Double(count) / rate >= 0.12
                        || tentative[channel].map({ next.agrees(with: $0, tolerance: rate * 0.0006) }) == true
                {
                    paths[channel] = next
                    residual = match.subtract(next, from: samples)
                }
                tentative[channel] = next
            } else {
                tentative.removeValue(forKey: channel)
            }
            // Split devices can introduce enough coloration to obscure the
            // waveform match. During our actual playback, don't start a turn
            // on residuals just above the room floor. Stronger independent
            // speech still reaches the recognizer in the same capture callback.
            let floor = max(0.0016, (roomFloor[channel] ?? 0.00036) * 4.8)
            let level =
                residual?.withUnsafeBufferPointer({ Self.level($0.baseAddress!, count: count) })
                ?? Self.level(input[channel], count: count)
            if level > 0, level < floor {
                residual = [Float](repeating: 0, count: count)
            }
            guard let residual else { continue }
            if filtered == nil,
                let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
                let destination = copy.floatChannelData
            {
                copy.frameLength = buffer.frameLength
                for lane in 0..<channels { destination[lane].update(from: input[lane], count: count) }
                filtered = copy
            }
            residual.withUnsafeBufferPointer { samples in
                if let base = samples.baseAddress {
                    filtered?.floatChannelData?[channel].update(from: base, count: count)
                }
            }
        }
        lock.lock()
        self.paths = paths
        self.tentative = tentative
        lock.unlock()
        return filtered ?? buffer
    }

    private static func level(_ samples: UnsafePointer<Float>, count: Int) -> Float {
        var power: Float = 0
        vDSP_svesq(samples, 1, &power, vDSP_Length(count))
        return (power / Float(count)).squareRoot()
    }

    /// Find the playback delay at reduced sample rate, then fit and subtract at
    /// capture resolution. Pauses and independent near-end speech pass through.
    private struct Matcher {
        struct Tap {
            let offset: Double
            let gain: Float
        }
        struct Path {
            let direct: Tap
            let reflection: Tap?

            func agrees(with previous: Self, tolerance: Double) -> Bool {
                guard abs(direct.offset - previous.direct.offset) <= tolerance,
                    abs(direct.gain - previous.direct.gain) <= abs(direct.gain) * 0.45
                else { return false }
                if let reflection, let oldReflection = previous.reflection {
                    return abs(reflection.offset - oldReflection.offset) <= tolerance
                        && abs(reflection.gain - oldReflection.gain) <= abs(direct.gain) * 0.25
                }
                return reflection == nil && previous.reflection == nil
            }
        }
        private let reference: [Float]
        private let coarse: [Float]
        private let squared: [Float]
        private let stride: Int
        private let count: Int
        private var lastOffset: Int { reference.count - count }

        init(reference: [Float], stride: Int, count: Int) {
            self.reference = reference
            self.stride = stride
            self.count = count
            coarse = reference.withUnsafeBufferPointer { Self.reduce($0, stride: stride) }
            var squared: [Float] = [0]
            squared.reserveCapacity(coarse.count + 1)
            for sample in coarse { squared.append(squared[squared.count - 1] + sample * sample) }
            self.squared = squared
        }

        func calibrate(_ input: UnsafeBufferPointer<Float>) -> Path? {
            guard var direct = fit(input, offsets: 0...lastOffset, minimum: 0.55) else { return nil }
            let originalPower = power(input)
            let afterDirect = residual(input, path: Path(direct: direct, reflection: nil))
            if power(afterDirect) <= originalPower * 0.006 { return Path(direct: direct, reflection: nil) }
            // Typical room reflections arrive just after the direct path.
            let first = max(0, Int(direct.offset) - stride * 240)
            let last = Int(direct.offset) - stride
            var reflected: Tap?
            if first <= last,
                var reflection = afterDirect.withUnsafeBufferPointer({ fit($0, offsets: first...last, minimum: 0.18) })
            {
                // A correlated reflection biases a single-tap fit. Refit both
                // around their first delays on successively isolated signals.
                for _ in 0..<3 {
                    var isolated = residual(input, path: Path(direct: reflection, reflection: nil))
                    if let refined = isolated.withUnsafeBufferPointer({
                        fit($0, offsets: vicinity(of: direct), minimum: 0.55)
                    }) {
                        direct = refined
                    }
                    isolated = residual(input, path: Path(direct: direct, reflection: nil))
                    if let refined = isolated.withUnsafeBufferPointer({
                        fit($0, offsets: vicinity(of: reflection), minimum: 0.18)
                    }) {
                        reflection = refined
                    }
                }
                reflected = reflection
            }
            let path = Path(direct: direct, reflection: reflected)
            return power(residual(input, path: path)) <= originalPower * 0.065 ? path : nil
        }

        func needsCalibration(_ residual: [Float]?, against input: UnsafeBufferPointer<Float>) -> Bool {
            guard let residual else { return true }
            return power(residual) > power(input) * 0.35
        }

        private func vicinity(of tap: Tap) -> ClosedRange<Int> {
            max(0, Int(tap.offset) - stride * 3)...min(lastOffset, Int(tap.offset) + stride * 3)
        }

        func subtract(_ path: Path, from input: UnsafeBufferPointer<Float>) -> [Float]? {
            var cleaned = residual(input, path: path)
            let inputPower = power(input)
            var residualPower = power(cleaned)
            guard residualPower < inputPower else { return nil }
            // Refine gains around the already known room delays only when
            // almost all capture energy is already accounted for by playback.
            if residualPower < inputPower * 0.02, residualPower > 0.0000002 * Float(count),
                let refined = refine(path, input: input)
            {
                let candidate = residual(input, path: refined)
                let candidatePower = power(candidate)
                if candidatePower < residualPower {
                    cleaned = candidate
                    residualPower = candidatePower
                }
            }
            // Residual volume below the minimum VAD floor cannot admit speech.
            // Preserve quieter independent speech when it is above that floor.
            if residualPower < 0.00000020 * Float(count) { return [Float](repeating: 0, count: count) }
            return cleaned
        }

        private func refine(_ path: Path, input: UnsafeBufferPointer<Float>) -> Path? {
            var direct = path.direct
            var reflection = path.reflection
            for _ in 0..<3 {
                let isolated = reflection.map { residual(input, path: Path(direct: $0, reflection: nil)) }
                let corrected =
                    isolated?.withUnsafeBufferPointer { fit($0, offsets: vicinity(of: path.direct), minimum: 0.82) }
                    ?? fit(input, offsets: vicinity(of: path.direct), minimum: 0.82)
                guard let corrected, abs(corrected.gain - path.direct.gain) < abs(path.direct.gain) * 0.20 else {
                    return nil
                }
                direct = corrected
                if let base = path.reflection {
                    let remainder = residual(input, path: Path(direct: direct, reflection: nil))
                    guard
                        let corrected = remainder.withUnsafeBufferPointer({
                            fit($0, offsets: vicinity(of: base), minimum: 0.55)
                        }),
                        abs(corrected.gain - base.gain) < abs(direct.gain) * 0.12
                    else { return nil }
                    reflection = corrected
                }
            }
            return Path(direct: direct, reflection: reflection)
        }

        private func residual(_ input: UnsafeBufferPointer<Float>, path: Path) -> [Float] {
            func value(_ tap: Tap, _ index: Int) -> Float {
                let coordinate = tap.offset + Double(index)
                let first = Int(coordinate)
                let next = min(reference.count - 1, first + 1)
                return (reference[first] + (reference[next] - reference[first]) * Float(coordinate - Double(first)))
                    * tap.gain
            }
            return (0..<count).map { index in
                let reflection = path.reflection.map { value($0, index) } ?? 0
                return input[index] - value(path.direct, index) - reflection
            }
        }

        private func fit(_ input: UnsafeBufferPointer<Float>, offsets: ClosedRange<Int>, minimum: Float) -> Tap? {
            guard input.count == count, count >= stride * 32 else { return nil }
            let near = Self.reduce(input, stride: stride)
            let nearPower = near.reduce(Float(0)) { $0 + $1 * $1 }
            guard nearPower > 0.00000002 * Float(near.count), coarse.count >= near.count else { return nil }
            var offset = 0
            var best: Float = 0
            coarse.withUnsafeBufferPointer { far in
                let first = offsets.lowerBound / stride
                let last = min(far.count - near.count, (offsets.upperBound + stride - 1) / stride)
                guard first <= last else { return }
                for start in first...last {
                    let power = squared[start + near.count] - squared[start]
                    guard power > 0.00000002 * Float(near.count) else { continue }
                    var dot: Float = 0
                    vDSP_dotpr(near, 1, far.baseAddress! + start, 1, &dot, vDSP_Length(near.count))
                    let score = dot * dot / (power * nearPower)
                    if score > best {
                        offset = start * stride
                        best = score
                    }
                }
            }
            guard best >= minimum * 0.70, let mic = input.baseAddress else { return nil }
            var micPower: Float = 0
            vDSP_svesq(mic, 1, &micPower, vDSP_Length(count))
            guard micPower > 0 else { return nil }
            let last = min(offsets.upperBound, offset + stride)
            let first = max(offsets.lowerBound, offset - stride)
            guard first <= last else { return nil }
            var exactOffset = first
            var gain: Float = 0
            var explained: Float = 0
            reference.withUnsafeBufferPointer { far in
                for start in first...last {
                    let source = far.baseAddress! + start
                    var dot: Float = 0
                    var power: Float = 0
                    vDSP_dotpr(mic, 1, source, 1, &dot, vDSP_Length(count))
                    vDSP_svesq(source, 1, &power, vDSP_Length(count))
                    guard power > 0 else { continue }
                    let score = dot * dot / (power * micPower)
                    if score > explained {
                        exactOffset = start
                        gain = dot / power
                        explained = score
                    }
                }
            }
            guard explained >= minimum else { return nil }
            var fraction: Float = 0
            if exactOffset > 0, exactOffset < lastOffset {
                reference.withUnsafeBufferPointer { far in
                    var left: Float = 0
                    var center: Float = 0
                    var right: Float = 0
                    let n = vDSP_Length(count)
                    let source = far.baseAddress! + exactOffset
                    vDSP_dotpr(mic, 1, source - 1, 1, &left, n)
                    vDSP_dotpr(mic, 1, source, 1, &center, n)
                    vDSP_dotpr(mic, 1, source + 1, 1, &right, n)
                    let curvature = left - 2 * center + right
                    if abs(curvature) > 0.0000001 { fraction = min(0.5, max(-0.5, 0.5 * (left - right) / curvature)) }
                }
            }
            return Tap(offset: Double(exactOffset) + Double(fraction), gain: gain)
        }

        private func power(_ samples: [Float]) -> Float {
            samples.withUnsafeBufferPointer { power($0) }
        }

        private func power(_ samples: UnsafeBufferPointer<Float>) -> Float {
            var energy: Float = 0
            if let start = samples.baseAddress { vDSP_svesq(start, 1, &energy, vDSP_Length(samples.count)) }
            return energy
        }

        private static func reduce(_ input: UnsafeBufferPointer<Float>, stride: Int) -> [Float] {
            (0..<(input.count / stride)).map { block in
                let start = block * stride
                var sum: Float = 0
                for index in start..<(start + stride) { sum += input[index] }
                return sum / Float(stride)
            }
        }
    }
}
