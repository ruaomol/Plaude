import SwiftUI
import AppKit

/// The same native, IME-aware editor as the text companion. Only an explicit
/// click in the message field asks the nonactivating panel to become key.
@MainActor struct ClawdCallComposer: View {
    @ObservedObject var call: ClawdCallController
    @Binding var typing: Bool
    @Binding var captions: Bool
    let caption: ClawdCallIslandPresentation.Caption?
    let enabled: Bool
    let small: Bool
    let taskMode: Bool
    let submit: () -> Void
    @ObservedObject var music: ClawdCallMusic
    let playing: Bool
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var focusRequest = false
    @ViewState private var height: CGFloat = 28
    private var store: AppStore { call.permissionStore }
    private var ready: Bool { call.canSendTyped(asTask: taskMode) }
    private var draft: Binding<String> { taskMode ? $call.taskText : $call.typed }
    private var placeholder: String { label(taskMode ? "添加任务…" : "消息") }
    private var ended: Bool { call.phase == .ended }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }

    var body: some View {
        VStack(spacing: 0) {
            if !taskMode {
                if let error = store.companionInputError {
                    Text(verbatim: error).font(Theme.sans(12)).foregroundStyle(Theme.clay).lineLimit(2)
                }
                if !call.annotationFiles.isEmpty || !call.screenSelectionQuote.isEmpty { attachments }
            }
            accessory
            HStack(spacing: 6) {
                if !taskMode {
                    Button(action: attach) { CallPhoneIcon(.plus, 21).foregroundStyle(Theme.text).frame(width: 32, height: 32) }
                        .buttonStyle(CallPaperButton()).disabled(!enabled)
                        .accessibilityIdentifier("clawd.call.attach")
                        .accessibilityLabel(label("添加附件")).help(label("添加附件"))
                }
                input
                if ready || (!taskMode && !ended) {
                    Button(action: ready ? submit : talk) {
                        if ready {
                            CDSIcon(symbol: "ArrowUp", size: 17).frame(width: 35, height: 35)
                        } else {
                            HStack(spacing: 5) {
                                CallPhoneIcon(.talk, 18)
                                Text(label("讲话")).font(Theme.sans(13, weight: .semibold))
                            }.padding(.horizontal, 12).frame(height: 35).fixedSize()
                        }
                    }.buttonStyle(CallPaperButton(primary: true)).disabled(!enabled)
                        .accessibilityIdentifier(ready ? "clawd.call.send" : "clawd.call.talk")
                        .accessibilityLabel(label(ready ? "发送" : "讲话"))
                }
            }.padding(.leading, taskMode ? 19 : 9).padding(.trailing, 8).padding(.vertical, small ? 5 : 8)
                .callPaper(radius: 26)
                .overlay(RoundedRectangle(cornerRadius: 26, style: .circular)
                    .stroke(typing ? Theme.text.opacity(0.32) : .clear, lineWidth: 1).allowsHitTesting(false))
        }
        .onChange(of: typing, initial: true) { _, value in
            focusRequest = value
            if !value, call.voiceCall { call.typingInput = false }
        }
        .animation(reduced ? nil : AppMotion.state, value: ready)
    }

    private func talk() {
        typing = false
        if call.microphoneMuted { call.toggleMicrophone() }
        if call.speaking || call.replying { call.interrupt() }
        captions = true
    }

    private var accessory: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if captions, let caption, !call.showingPhoneMessage {
                ClawdCallInkSurface(content: caption.input ? .recognized(caption.text) : .reply(caption.text),
                                    activity: call.activity, level: call.outputLevel, reduced: reduced,
                                    messageID: caption.messageID)
                    .frame(maxWidth: .infinity).frame(height: 41).clipped()
                    .padding(.bottom, 3)
                    .accessibilityIdentifier("clawd.call.live-caption")
            } else {
                Spacer(minLength: 0)
            }
            mascot
        }.padding(.leading, 6).padding(.trailing, 10)
    }

    // The last visible pixel row of the phone rig is y=15. Keep the feet
    // on the composer boundary even when the native editor grows.
    private var mascot: some View {
        let url = call.artwork(call.asset)
        let face = call.expression.asset.map { ClawdAssets.directory.appendingPathComponent($0) }
        let viewport = "-2 1 22 14"
        let unit: CGFloat = small ? 2.5 : 3
        return Group {
            if playing {
                ClawdMusicCharacter(music: music, reduced: reduced, character: call.character)
            } else if reduced {
                StaticClawdSVG(url: url, viewport: viewport, face: face)
            } else {
                OriginalClawdSVG(url: url, viewport: viewport, reduceMotion: false, face: face,
                                 transitionDuration: 0.16, expressive: true)
            }
        }.frame(width: 22 * unit, height: 14 * unit)
            .allowsHitTesting(false).accessibilityElement(children: .ignore)
            .accessibilityLabel(label(call.status)).accessibilityIdentifier("clawd.call.character-stage")
    }

    @ViewBuilder private var input: some View {
        if typing {
            ClawdQuickEditor(text: draft, height: $height, placeholder: placeholder, submit: submit,
                             fontSize: 14, minHeight: 27, maxHeight: small ? 30 : 65, enabled: enabled,
                             onReady: { view in
                guard focusRequest, typing else { return }
                DispatchQueue.main.async { [weak view] in
                    guard focusRequest, typing, enabled, call.voiceCall, let view, let window = view.window,
                          window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return }
                    focusRequest = false
                    window.makeKeyAndOrderFront(nil)
                    if window.makeFirstResponder(view) { call.typingInput = true }
                }
            }, pasteAttachments: { board in !taskMode && store.pasteCompanionAttachments(board) }, onEditingChanged: { value in
                if call.voiceCall { call.typingInput = value && typing }
            })
            .frame(maxWidth: .infinity).frame(height: min(height, small ? 30 : 65))
            Button { typing = false } label: {
                CDSIcon(symbol: "Keyboard", size: 15).frame(width: 22, height: 28)
            }.buttonStyle(CallPaperButton()).accessibilityIdentifier("clawd.call.Keyboard")
                .accessibilityLabel(label("收起键盘"))
        } else {
            Button { typing = true } label: {
                Text(verbatim: draft.wrappedValue.isEmpty ? placeholder : draft.wrappedValue)
                    .font(Theme.sans(15)).foregroundStyle(draft.wrappedValue.isEmpty ? CallPaper.quiet : Theme.text)
                    .lineLimit(1).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!enabled).accessibilityIdentifier("clawd.call.Keyboard")
                .accessibilityLabel(label("键盘输入"))
        }
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !call.screenSelectionQuote.isEmpty {
                    chip(call.screenSelectionQuote, title: "移除引用", remove: call.removeScreenSelectionQuote)
                }
                ForEach(call.annotationFiles) { file in
                    chip(file.url.lastPathComponent, title: "移除附件") {
                        store.companionInput.files.removeAll { $0.id == file.id }
                        store.companionInput.screenAnnotations.removeAll { $0.id == file.id }
                        if store.companionInput.observationFile == file.url {
                            store.companionInput.observationFile = nil; store.companionInput.observation = .null
                        }
                    }
                }
            }
        }.frame(height: 28)
    }

    private func chip(_ text: String, title: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: text).font(Theme.sans(12)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150)
            Button(action: remove) { CDSIcon(symbol: "X", size: 12).frame(width: 20, height: 20) }
                .buttonStyle(CallPaperButton()).accessibilityLabel(label(title))
        }.padding(.leading, 9).padding(.trailing, 4).frame(height: 26).background(CallPaper.reply, in: Capsule())
    }

    private func attach() {
        let lifetime = call.lifetime, session = store.companionInputSessionID, profile = store.profile
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, call.voiceCall, call.lifetime == lifetime, store.profile == profile,
                  store.companionInputSessionID == session, !call.screenAnnotationRecording else { return }
            do { try store.addCompanionAttachments(panel.urls); store.companionInputError = nil }
            catch { store.companionInputError = error.localizedDescription }
        }
    }
}
