import Foundation
import PiKit
import Darwin

/// Local synthesis transport. Only complete spoken sentences and PCM cross
/// this process boundary. The call retains ownership of playback and input.
@MainActor final class CompanionCharacterSpeech {
    private let enableCoreML: Bool
    private struct Event: Decodable, Sendable {
        let event: String
        let id: String?
        let character: String?
        let sampleRate: Int?
        let data: Data?
        enum CodingKeys: String, CodingKey {
            case event, id, character, data
            case sampleRate = "sample_rate"
        }

        func samples() -> [Float]? {
            guard let data, data.count > 0, data.count.isMultiple(of: 2),
                  let sampleRate, (16_000...48_000).contains(sampleRate) else { return nil }
            return data.withUnsafeBytes { bytes in
                let frames = bytes.count / 2
                let outputFrames = frames * 22_050 / sampleRate
                let step = Double(sampleRate) / 22_050
                func sample(_ frame: Int) -> Float {
                    let word = bytes.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self)
                    return Float(Int16(littleEndian: word)) / 32_768
                }
                return (0..<outputFrames).map { index in
                    let source = Double(index) * step
                    let first = Int(source), second = min(first + 1, frames - 1)
                    let mix = Float(source - Double(first))
                    return sample(first) * (1 - mix) + sample(second) * mix
                }
            }
        }
    }

    private struct Request: Encodable, Sendable {
        let op: String
        let id: String
        var text: String?
        var style: String?
    }

    private let sending = DispatchQueue(label: "local.plaude.character-speech.input")
    private var process: Process?
    private var input: FileHandle?
    private var character: CompanionCallCharacter?
    private var ready = false
    private var processID = UUID()
    private var requests: [Request] = []
    private var active: Request?
    private var sentFirstPCM = false
    private var deadline: Task<Void, Never>?
    var onPCM: (([Float], CompanionExpression?) -> Void)?
    var onFailure: (() -> Void)?
    var pending: Bool { active != nil || !requests.isEmpty }

    init(enableCoreML: Bool = true) {
        self.enableCoreML = enableCoreML
    }

    func warm(_ selected: CompanionCallCharacter) {
        if character == selected, process != nil { return }
        stop()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configured = ProcessInfo.processInfo.environment["PLAUDE_CALL_VOICE_ROOT"]
        let root = configured.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            ?? home.appendingPathComponent("AmadeusYukino/voice", isDirectory: true)
        let executable = root.appendingPathComponent(".venv-s2s/bin/python")
        let input = Pipe(), output = Pipe(), child = Process()
        child.executableURL = executable
        let script = DesktopBridge.resources.appendingPathComponent("companion_character_tts.py")
        var arguments = ["-u", script.path, "--voice-root", root.path, "--character", selected.rawValue]
        if !enableCoreML { arguments.append("--disable-coreml") }
        child.arguments = arguments
        // The synthesizer needs a Python runtime and local assets, with no
        // Pi credentials or another application's runtime environment.
        child.environment = [
            "PATH": "/usr/bin:/bin:/opt/homebrew/bin", "HOME": home.path,
            "LANG": "en_US.UTF-8", "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1",
            "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1"
        ]
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            onFailure?()
            return
        }
        do { try child.run() }
        catch { onFailure?(); return }
        process = child
        character = selected
        self.input = input.fileHandleForWriting
        let token = processID
        armDeadline()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            Self.read(reader) { event, pcm in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.processID == token else { return }
                    self.receive(event, pcm: pcm)
                }
            }
        }
    }

    func enqueue(_ text: String, character selected: CompanionCallCharacter, expression: CompanionExpression) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        warm(selected)
        guard process != nil else { return }
        requests.append(.init(op: "synthesize", id: UUID().uuidString, text: text, style: expression.rawValue))
        sendNext()
    }

    func cancel() {
        requests.removeAll()
        if let active {
            self.active = nil
            deadline?.cancel()
            write(.init(op: "cancel", id: active.id))
        }
    }

    func stop() {
        processID = UUID()
        deadline?.cancel()
        deadline = nil
        requests.removeAll()
        active = nil
        ready = false
        if let input { sending.async { try? input.close() } }
        input = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
        character = nil
    }

    private func sendNext() {
        guard ready, active == nil, !requests.isEmpty else { return }
        let request = requests.removeFirst()
        active = request
        sentFirstPCM = false
        armDeadline()
        write(request)
    }

    private func write(_ request: Request) {
        guard let input else { return }
        let token = processID
        sending.async { [weak self] in
            do {
                var bytes = try JSONEncoder().encode(request)
                bytes.append(10)
                try input.write(contentsOf: bytes)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.processID == token else { return }
                    self.failed()
                }
            }
        }
    }

    private func armDeadline() {
        deadline?.cancel()
        let token = processID
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, self.processID == token else { return }
            self.failed()
        }
    }

    private func receive(_ event: Event?, pcm: [Float]?) {
        guard let event else { failed(); return }
        if event.event == "ready" {
            guard !ready, event.character == character?.rawValue else { failed(); return }
            ready = true
            deadline?.cancel()
            sendNext()
            return
        }
        if event.event == "error", event.id == nil { failed(); return }
        guard let active, event.id == active.id else { return }
        switch event.event {
        case "pcm":
            guard let pcm, !pcm.isEmpty else { failed(); return }
            armDeadline()
            let expression = sentFirstPCM ? nil : active.style.flatMap(CompanionExpression.init(rawValue:))
            sentFirstPCM = true
            onPCM?(pcm, expression)
        case "done", "cancelled":
            self.active = nil
            deadline?.cancel()
            sendNext()
        default:
            failed()
        }
    }

    private func failed() {
        stop()
        onFailure?()
    }

    nonisolated private static func read(_ handle: FileHandle, deliver: (Event?, [Float]?) -> Void) {
        defer { try? handle.close() }
        var buffer = Data()
        var bytes = [UInt8](repeating: 0, count: 8_192)
        while true {
            let count = bytes.withUnsafeMutableBytes {
                Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            buffer.append(contentsOf: bytes.prefix(count))
            while let end = buffer.firstIndex(of: 10) {
                guard buffer.distance(from: buffer.startIndex, to: end) <= 256 * 1024,
                      let event = try? JSONDecoder().decode(Event.self, from: buffer[..<end]) else {
                    deliver(nil, nil)
                    return
                }
                deliver(event, event.event == "pcm" ? event.samples() : nil)
                buffer.removeSubrange(...end)
            }
            if buffer.count > 256 * 1024 { break }
        }
        deliver(nil, nil)
    }
}
