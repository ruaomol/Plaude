import Foundation

/// Adapter for Piri's native DesktopToolbox host. Ownership and raw intentions
/// come from Plaude's active turn, never from model arguments.
@MainActor
final class PiriNativeHost {
    static let names: Set<String> = ["desktop_app", "desktop_observe", "desktop_action",
                                      "local_files", "ego_browser", "media_playback"]

    // SwiftPM probes run unbundled. Installed builds resolve exclusively
    // inside their own RuntimeBridge, never against another application.
    private static var directory: URL {
        #if DEBUG
        if Bundle.main.bundleURL.pathExtension != "app" {
            return PlaudeEdition.resourceRoot.appendingPathComponent(".build/PiriHost")
        }
        #endif
        return DesktopBridge.resources
    }
    static var executable: URL {
        directory.appendingPathComponent("plaude-native-host")
    }
    static var catalog: URL {
        directory.appendingPathComponent("piri-native-tools.json")
    }
    static var extensionFile: URL {
        DesktopBridge.resources.appendingPathComponent("piri-native-tools.mjs")
    }
    static var installedCatalog: String? {
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              FileManager.default.isReadableFile(atPath: extensionFile.path),
              let data = try? Data(contentsOf:catalog), data.count < 128_000,
              let rows = try? JSONSerialization.jsonObject(with:data) as? [[String:Any]],
              rows.count == names.count, Set(rows.compactMap { $0["name"] as? String }) == names,
              let text = String(data:data,encoding:.utf8) else { return nil }
        return text
    }

    private let executableURL: URL
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var generation = UUID()
    private var owner: UUID?
    private var context = ""
    private var pending: [String:CheckedContinuation<JSON, Error>] = [:]
    private var timers: [String:Task<Void, Never>] = [:]
    private let writer = DispatchQueue(label:"Plaude.PiriNative.write")

    init(executable: URL? = nil) { self.executableURL = executable ?? Self.executable }

    func begin(owner: UUID, userRequest: String) async throws -> String {
        if self.owner == owner, process?.isRunning == true { return context }
        if let prior = self.owner { finish(owner: prior, aborted: true) }
        try start()
        let token=generation
        self.owner = owner
        let raw=String(userRequest.prefix(4096))
        let result=try await exchange(["op":.string("begin"),"owner":.string(owner.uuidString),
                                       "request":.string(raw)], timeout:8)
        guard generation == token, self.owner == owner else { throw CancellationError() }
        context=String(result["context"].string.prefix(12_000))
        return context
    }

    func call(owner: UUID, name: String, args: JSON, approved: Bool) async throws -> JSON {
        guard self.owner == owner, Self.names.contains(name),
              case .object = args, args.pretty.utf8.count <= 48_000 else {
            throw RPCError("Piri 工具请求不属于当前回合。")
        }
        let token=generation
        let result=try await exchange(["op":.string("call"),"owner":.string(owner.uuidString),"name":.string(name),
                                       "args":args,"approved":.bool(approved)], timeout:75)
        guard generation == token, self.owner == owner else { throw CancellationError() }
        let source=result["image"]
        let image=source["data"].string.isEmpty ? source.string : source["data"].string
        let mime=source["mediaType"].string.isEmpty ? result["imageMIME"].string : source["mediaType"].string
        let frame=result["frame"].string.isEmpty ? result["desktopFrameChange"] : result["frame"]
        var report: [String:JSON] = [
            "ok":.bool(result["ok"] == .bool(true)), "text":result["text"], "frame":frame,
            "desktopInputNeedsReview":result["desktopInputNeedsReview"],
            "desktopWindow":result["desktopWindow"].isNull
                ? .object(["pid":result["windowPID"],"windowID":result["windowID"]])
                : result["desktopWindow"], "completedTurnReply":result["completedTurnReply"]
        ]
        // Keep the original final tool receipt in the model stream. Plaude's
        // own call controller, unlike Piri, speaks model events, so we do not
        // request that Pi abort before it has delivered that final reply.
        if !image.isEmpty, image.utf8.count <= 5_000_000, ["image/png","image/jpeg"].contains(mime) {
            report["image"] = .string(image); report["imageMIME"] = .string(mime)
        }
        return .object(report)
    }

    // Invalidate the caller synchronously. The serial pipe orders cancel/finish
    // before the next begin, without making the microphone wait for an ACK.
    func finish(owner: UUID, aborted: Bool) {
        guard self.owner == owner else { return }
        self.owner = nil
        context = ""
        let cancelled = aborted || !pending.isEmpty
        if cancelled { cancelPending() }
        guard let input, process?.isRunning == true else { return }
        let packet = ["id": UUID().uuidString, "op": cancelled ? "cancel" : "finish", "owner": owner.uuidString]
        do {
            var bytes = try JSONEncoder().encode(packet)
            bytes.append(10)
            write(bytes, to: input)
        } catch { stop() }
    }

    private func cancelPending() {
        let waiting = pending
        pending.removeAll()
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        for item in waiting.values { item.resume(throwing: CancellationError()) }
    }

    private func write(_ bytes: Data, to handle: FileHandle) {
        let token = generation
        writer.async { [weak self] in
            do { try handle.write(contentsOf: bytes) }
            catch {
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    self.stop()
                }
            }
        }
    }

    func stop() {
        let old=process
        generation=UUID(); owner=nil; context=""
        output?.readabilityHandler=nil
        process=nil; input=nil; output=nil
        if old?.isRunning == true { old?.terminate() }
        cancelPending()
    }

    private func start() throws {
        if process?.isRunning == true { return }
        guard FileManager.default.isExecutableFile(atPath:executableURL.path) else {
            throw RPCError("当前应用包未包含 Piri 原生工具宿主。")
        }
        let p=Process(), stdin=Pipe(), stdout=Pipe()
        p.executableURL=executableURL
        p.arguments=["--plaude-native-host"]
        p.currentDirectoryURL=executableURL.deletingLastPathComponent()
        p.environment=[
            "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME":FileManager.default.homeDirectoryForCurrentUser.path,
            "TMPDIR":FileManager.default.temporaryDirectory.path,
            "LANG":"en_US.UTF-8"
        ]
        p.standardInput=stdin; p.standardOutput=stdout
        p.standardError=FileHandle.nullDevice
        let token=generation
        let framer=PiriHostFramer { [weak self] lines in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                for data in lines {
                    guard let response=try? JSONDecoder().decode(JSON.self,from:data) else { continue }
                    self.receive(response)
                }
            }
        }
        stdout.fileHandleForReading.readabilityHandler={ handle in
            let data=handle.availableData
            if data.isEmpty { handle.readabilityHandler=nil }
            else { framer.receive(data) }
        }
        p.terminationHandler={ [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.stop()
            }
        }
        do {
            try p.run()
            process=p; input=stdin.fileHandleForWriting; output=stdout.fileHandleForReading
        } catch {
            stdout.fileHandleForReading.readabilityHandler=nil
            throw error
        }
    }

    private func exchange(_ value:[String:JSON], timeout: Int) async throws -> JSON {
        guard let input, process?.isRunning == true else { throw RPCError("Piri 原生工具宿主未运行。") }
        let id=UUID().uuidString, token=generation
        var packet=value
        packet["id"] = .string(id)
        var line=try JSONEncoder().encode(JSON.object(packet)); line.append(10)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                pending[id]=waiter
                timers[id]=Task { @MainActor [weak self] in
                    do { try await Task.sleep(for:.seconds(timeout)) } catch { return }
                    guard let self,self.generation == token, let waiter=self.pending.removeValue(forKey:id) else { return }
                    self.timers.removeValue(forKey:id)
                    waiter.resume(throwing:RPCError("Piri 原生工具等待超时。请先重新观察，不会自动重试。"))
                    self.stop()
                }
                write(line, to: input)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if let self,self.generation == token,self.pending[id] != nil { self.stop() }
            }
        }
    }

    private func receive(_ response: JSON) {
        let id=response["id"].string
        guard !id.isEmpty,let waiter=pending.removeValue(forKey:id) else { return }
        timers.removeValue(forKey:id)?.cancel()
        guard response["ok"] == .bool(true) else {
            let detail=response["error"].string
            waiter.resume(throwing:RPCError(detail.isEmpty ? "Piri 原生宿主未能完成请求。" : detail))
            return
        }
        waiter.resume(returning:response["result"].isNull ? response : response["result"])
    }
}

private final class PiriHostFramer: @unchecked Sendable {
    private let lock=NSLock()
    private var buffer=Data()
    private let publish: @Sendable ([Data]) -> Void
    init(_ publish: @escaping @Sendable ([Data]) -> Void) { self.publish=publish }
    func receive(_ data:Data) {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(data)
        var ready:[Data]=[]
        while let i=buffer.firstIndex(of:10) {
            if i > buffer.startIndex && i-buffer.startIndex < 8_000_000 { ready.append(Data(buffer[..<i])) }
            buffer.removeSubrange(...i)
        }
        if buffer.count > 8_000_000 { buffer.removeAll() }
        if !ready.isEmpty { publish(ready) }
    }
}
