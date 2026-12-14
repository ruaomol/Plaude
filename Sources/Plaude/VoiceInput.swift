import SwiftUI
import AVFoundation
import Speech

@MainActor protocol DictationSession: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var onStatus: ((String) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var onUtterance: ((String) -> Void)? { get set }
    var onSpeechStart: (() -> Void)? { get set }
    var onEndpoint: (() -> Void)? { get set }
    func configureForCall()
    func configureForWake(phrases: [String])
    func start()
    func finish() async -> String
    func cancel()
}
extension DictationSession {
    var onUtterance: ((String) -> Void)? { get { nil } set {} }
    var onSpeechStart: (() -> Void)? { get { nil } set {} }
    var onEndpoint: (() -> Void)? { get { nil } set {} }
    func configureForCall() {}
    func configureForWake(phrases: [String]) {}
}
@available(macOS 26.0, *) extension SpeechListen: DictationSession {}

@MainActor final class VoiceInput: ObservableObject {
    enum Phase { case idle, preparing, listening, finishing }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var level: Float = 0
    @Published private(set) var status = ""
    @Published private(set) var requestingPermission = false
    @Published var error: String?
    var active: Bool { phase != .idle }
    private var session: (any DictationSession)?
    private var generation = 0
    var captureRevision: Int { generation }
    private var onText: ((String) -> Void)?
    private let requestMicrophone: () async -> Bool
    private let makeSession: () -> any DictationSession
    private let makeCallSession: () -> any DictationSession
    private let requestSpeechAuthorization: () async -> Bool
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onEndpoint: (() -> Void)?

    init(callGraph:ClawdAudioGraph? = nil, duetCall: Bool = false) {
        requestMicrophone = {
            let state = AVCaptureDevice.authorizationStatus(for: .audio)
            if state != .notDetermined { return state == .authorized }
            return await AVCaptureDevice.requestAccess(for: .audio)
        }
        requestSpeechAuthorization = {
            if #available(macOS 26, *) { return true }
            let state = SFSpeechRecognizer.authorizationStatus()
            if state != .notDetermined { return state == .authorized }
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0 == .authorized) }
            }
        }
        makeSession = {
            if #available(macOS 26.0, *) { return SpeechListen() }
            else { return LegacyDictation() }
        }
        makeCallSession = {
            if #available(macOS 26.0, *) {
                let capture = NativeCallSpeech(graph: callGraph)
                if duetCall { capture.configureForDuet() }
                return capture
            }
            else { return LegacyDictation() }
        }
    }
    init(requestMicrophone: @escaping () async -> Bool, makeSession: @escaping () -> any DictationSession) {
        self.requestMicrophone=requestMicrophone;self.makeSession=makeSession
        self.makeCallSession=makeSession
        requestSpeechAuthorization = { true }
    }

    func start(continuous: Bool = false, wakePhrases: [String] = [], onText: @escaping (String) -> Void) {
        guard !active else { return }
        generation += 1
        let token = generation
        self.onText = onText; error = nil; phase = .preparing; status = "正在准备听写…";requestingPermission=true
        Task { [self] in
            let microphone = await requestMicrophone()
            guard token == generation else { return }
            guard microphone else { fail("麦克风权限未开启。请在系统设置的“隐私与安全性 → 麦克风”中允许 Plaude。"); return }
            let speech = await requestSpeechAuthorization()
            guard token == generation else { return }
            guard speech else { fail("请在系统设置中允许 Plaude 使用语音识别。");return }
            requestingPermission=false
            let engine = continuous ? makeCallSession():makeSession()
            if continuous { engine.configureForCall() }
            else if !wakePhrases.isEmpty { engine.configureForWake(phrases: wakePhrases) }
            engine.onUtterance = { [weak self] text in
                guard let self, token == self.generation, self.phase != .finishing else { return }
                self.onUtterance?(text)
            }
            engine.onSpeechStart = { [weak self] in
                guard let self, token == self.generation else { return }
                self.onSpeechStart?()
            }
            engine.onEndpoint = { [weak self] in
                guard let self,token == self.generation else { return };self.onEndpoint?()
            }
            engine.onPartial = { [weak self] text in
                guard let self, token == self.generation else { return }
                if self.phase != .finishing { self.phase = .listening }; self.onText?(text)
            }
            engine.onError = { [weak self] message in
                guard let self, token == self.generation else { return }
                self.fail(message)
            }
            engine.onStatus = { [weak self] status in
                guard let self, token == self.generation else { return }
                self.status = status
                if status == "正在听写…", self.phase != .finishing { self.phase = .listening }
            }
            engine.onLevel = { [weak self] level in
                guard let self, token == self.generation else { return }
                self.level = level
            }
            session = engine; engine.start()
        }
    }
    func finish() async {
        guard active, phase != .finishing else { return }
        phase = .finishing; status = "正在完成听写…"
        let token = generation
        let final = await session?.finish() ?? ""
        guard token == generation else { return }
        if !final.isEmpty { onText?(final) }
        generation += 1; session = nil; phase = .idle; level = 0; status = ""; onText = nil;requestingPermission=false
    }
    func cancel() {
        generation += 1; session?.cancel(); session = nil
        phase = .idle; level = 0; status = ""; onText = nil;requestingPermission=false
    }
    private func fail(_ message: String) { cancel(); error = message }
}

/// Real on-device Speech-framework fallback for macOS 14–25.
@MainActor private final class LegacyDictation: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?
    private var continuous = false
    private var heard = false
    private var recognitionEpoch = UUID()
    func configureForCall() { continuous = true }
    private var wakePhrases: [String] = []
    func configureForWake(phrases: [String]) { wakePhrases = phrases }
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var active = false
    private var installedTap = false
    func start() {
        active = true
        SFSpeechRecognizer.requestAuthorization { [weak self] authorization in
            Task { @MainActor in
                guard let self, self.active else { return }
                guard authorization == .authorized else { self.onError?("请在系统设置中允许 Plaude 使用语音识别。"); return }
                do { try self.begin() } catch { self.cancel(); self.onError?(error.localizedDescription) }
            }
        }
    }
    private func begin() throws {
        if continuous { try CallAudioPolicy.configure(engine.inputNode) }
        let locale = Locale(identifier: Locale.preferredLanguages.first ?? "zh-CN")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw NSError(domain: "Plaude.Dictation", code: 1, userInfo: [NSLocalizedDescriptionKey: "此系统语言的本机听写模型不可用。请先在 macOS 设置中启用听写。"])
        }
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = true; request.addsPunctuation = true
        request.contextualStrings = Array(wakePhrases.prefix(100))
        self.request = request
        let token=UUID();recognitionEpoch=token
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.active,self.recognitionEpoch == token else { return }
                if let result {
                    self.text = result.bestTranscription.formattedString
                    if self.continuous, !self.heard, !self.text.isEmpty { self.heard = true; self.onSpeechStart?() }
                    self.onPartial?(self.text)
                    if (self.continuous || !self.wakePhrases.isEmpty), result.isFinal {
                        if self.continuous { self.onUtterance?(self.text) }
                        guard self.active else { return }
                        self.stop(); self.task = nil; self.request = nil
                        self.text = ""; self.heard = false
                        do { try self.begin() } catch { self.cancel(); self.onError?(error.localizedDescription) }
                        return
                    }
                }
                if let error, self.engine.isRunning { self.cancel(); self.onError?(error.localizedDescription) }
            }
        }
        let node = engine.inputNode, format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Plaude.Dictation", code: 2, userInfo: [NSLocalizedDescriptionKey: "没有可用的麦克风。"])
        }
        try node.installPlaudeTap(onBus: 0, bufferSize: 2048) { [weak self] buffer, _ in
            request.append(buffer)
            let frames=Int(buffer.frameLength)
            guard frames>0,let data=buffer.floatChannelData?[0] else { return }
            var energy:Float=0
            for i in 0..<frames { energy += data[i]*data[i] }
            let level=(energy/Float(frames)).squareRoot()
            Task { @MainActor in guard let self,self.active else { return };self.onLevel?(level) }
        }
        installedTap = true; engine.prepare(); try engine.start(); onStatus?("正在听写…")
    }
    func finish() async -> String {
        stop(); request?.endAudio()
        let limit = Date().addingTimeInterval(2)
        while task?.state == .running, Date() < limit { try? await Task.sleep(nanoseconds: 50_000_000) }
        let final = text; cancel(); return final
    }
    func cancel() { recognitionEpoch=UUID();active = false; stop(); request?.endAudio(); task?.cancel(); task = nil; request = nil }
    private func stop() { if engine.isRunning { engine.stop() }; if installedTap { engine.inputNode.removeTap(onBus: 0); installedTap = false } }
}
