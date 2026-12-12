import AppKit
import Foundation
import UniformTypeIdentifiers
import PiKit

/// A user's note belongs to one captured image, independently of the shared
/// instruction. The file path is an internal identity, never prompt content.
struct ClawdScreenAnnotationPage: Identifiable, Equatable {
    var url: URL
    var text: String
    var observation: JSON = .null
    var id: String { url.path }
}

/// AppStore owns this draft across the desktop, full call and shared island.
struct ClawdCompanionInput {
    var text = ""
    var taskText = ""
    var selection = ""
    var files: [Attachment] = []
    var screenAnnotations: [ClawdScreenAnnotationPage] = []
    var observation: JSON = .null
    var observationFile: URL?
    var hasPayload:Bool { !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !files.isEmpty }
    var validObservation: JSON { files.contains(where: { $0.url == observationFile }) ? observation:.null }
    var validScreenAnnotations: [ClawdScreenAnnotationPage] {
        let pages=Dictionary(screenAnnotations.map { ($0.id,$0) },uniquingKeysWith:{ _,latest in latest })
        var included=Set<String>()
        return files.compactMap { file in
            guard file.block["type"].string == "image",included.insert(file.id).inserted else { return nil }
            return pages[file.id]
        }
    }
    func prompt(_ instruction: String) -> String {
        let original=SelectionQuote.prompt(instruction, quotes: selection.isEmpty ? [] : [.init(text: selection, source: "选中的文字")])
        let notes=validScreenAnnotations.compactMap { page -> String? in
            guard !page.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  let index=files.firstIndex(where:{$0.id==page.id}) else { return nil }
            return InterfaceLanguage.format("附件 %d 的圈选说明：",index+1)+"\n"+page.text
        }
        guard !notes.isEmpty else { return original }
        return ([original]+notes).filter{!$0.isEmpty}.joined(separator:"\n\n")
    }
}

struct ClawdTranslation: Identifiable {
    let id: UUID
    let source: String
    var text = ""
    var running = true
    var error: String?
    var image: Attachment?
}

extension AppStore {
    func restoreCompanionDraft(_ failed:ClawdCompanionInput) {
        var recovered=failed
        let current=companionInput
        if !current.text.isEmpty,current.text != recovered.text { recovered.text += (recovered.text.isEmpty ? "":"\n")+current.text }
        if !current.taskText.isEmpty, current.taskText != recovered.taskText {
            recovered.taskText += (recovered.taskText.isEmpty ? "" : "\n") + current.taskText
        }
        if !current.selection.isEmpty,current.selection != recovered.selection { recovered.selection += (recovered.selection.isEmpty ? "":"\n\n")+current.selection }
        let ids=Set(recovered.files.map(\.id));recovered.files += current.files.filter{!ids.contains($0.id)}
        // Keep the failed turn's associations and order; a current page is the
        // user's newer edit, including an intentionally emptied note.
        var pages=[ClawdScreenAnnotationPage](),positions=[String:Int]()
        for page in recovered.screenAnnotations+current.screenAnnotations {
            if let index=positions[page.id] { pages[index]=page }
            else { positions[page.id]=pages.count;pages.append(page) }
        }
        recovered.screenAnnotations=pages
        if recovered.validObservation.isNull { recovered.observation=current.validObservation;recovered.observationFile=current.observationFile }
        companionInput=recovered
    }
}

enum ClawdAttachmentReader {
    static func read(_ url: URL) throws -> Attachment {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 5 * 1024 * 1024 else { throw RPCError("\(url.lastPathComponent) exceeds the 5 MB attachment limit.") }
        let data = try Data(contentsOf: url), type = UTType(filenameExtension: url.pathExtension)
        let block: JSON
        if type?.conforms(to: .image) == true, let mime = type?.preferredMIMEType,
           ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) {
            block = .object(["type": .string("image"), "mimeType": .string(mime), "data": .string(data.base64EncodedString())])
        } else if let text = String(data: data, encoding: .utf8), !data.contains(0), size <= 512 * 1024 {
            block = .object(["type": .string("resource"), "resource": .object(["uri": .string(url.absoluteString), "mimeType": .string(type?.preferredMIMEType ?? "text/plain"), "text": .string(text)])])
        } else { throw RPCError("\(url.lastPathComponent): attach UTF-8 text up to 512 KB, or PNG/JPEG/GIF/WebP up to 5 MB.") }
        return .init(url: url, block: block)
    }
}

/// Uses the existing tool-free Pi reading route. No session, memory or
/// background agent is created for a translation, and it never speaks.
@MainActor final class ClawdTranslationRequest {
    private var query: Task<Void, Never>?
    private var emit: ((String, Bool, String?) -> Void)?
    private var text = ""
    func stop() {
        query?.cancel(); query = nil
        finish(nil)
    }
    func start(text source: String, language: String, model: String, profile: String, image: Attachment? = nil, emit: @escaping (String, Bool, String?) -> Void) {
        stop(); self.emit = emit; text = ""
        let question = "Translate the reference text or screenshot into \(language == "en" ? "English" : "Simplified Chinese"). Return only the translation, preserving formatting, lists and layout."
        query = Task { [weak self] in
            do {
                try await ACPClient.query(reference: String(source.prefix(16000)), question: question, image: image?.block, model: model) { [weak self] value in
                    guard !Task.isCancelled else { return }
                    self?.text = value
                    self?.emit?(value, true, nil)
                }
                if !Task.isCancelled { self?.finish(nil) }
            } catch {
                if !Task.isCancelled { self?.finish("翻译暂时不可用，请重试") }
            }
        }
    }
    private func finish(_ error: String?) {
        let callback = emit
        emit = nil
        callback?(text, false, error)
    }
    deinit { query?.cancel() }
}
