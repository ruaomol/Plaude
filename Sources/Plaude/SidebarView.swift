import SwiftUI
import AppKit

struct SidebarView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reducedMotion
    let chromeWidth: CGFloat
    @Binding var preferredWidth: Double
    let maximum: Double
    let interactive: Bool
    let onResize: (Double?) -> Void
    @ViewState private var railGeometry = SidebarRailGeometry()
    @ViewState private var callHovered = false
    var body: some View {
        GeometryReader { rail in
        ZStack(alignment: .topLeading) {
            SidebarWebSurface(railGeometry: railGeometry).frame(width: chromeWidth)
            if store.mode == .duet {
                DotSidebar().padding(.top, 46).frame(width: chromeWidth)
            }
            GeometryReader { geometry in
                // Match workspace-sidebar-chrome in sidebar.css. Keep the real
                // CDS selector in this WebView so its tooltip can extend below
                // the titlebar, and let native window dragging pass it through.
                let width = geometry.size.width
                let bot = store.mode == .bot
                let compact = bot && width < 230
                let modeWidth = min(100, width - (bot ? (compact ? 122 : 154) : 116))
                let modeLeading = width - (compact ? 6 : 8) - modeWidth
                let duetLeading: CGFloat = compact ? 76 : min(106, max(84, width - 182))
                let duetWidth: CGFloat = compact ? 20 : 30
                let callLeading: CGFloat = compact ? 96 : min(modeLeading - 30, duetLeading + 34)
                let callWidth: CGFloat = compact ? 20 : min(32, modeLeading - callLeading - 2)
                ZStack {
                    WindowDragArea(excluding: [
                        CGRect(x: modeLeading, y: 10, width: modeWidth, height: 28)
                    ] + (bot ? [
                        CGRect(x: duetLeading, y: 10, width: duetWidth, height: 28),
                        CGRect(x: callLeading, y: 10, width: callWidth, height: 28)
                    ] : []))
                    HStack(spacing: 0) {
                        Color.clear.frame(width: bot ? callLeading : 84).allowsHitTesting(false)
                        if store.mode == .bot {
                            let label = store.botVoice?.active == true ? "返回通话" : "语音通话"
                            Button {
                                if store.botVoice?.active == true { Task { await store.revealBotVoice() } }
                                else if store.isBotHomePage { Task { await store.startBotVoiceFromHome() } }
                                else { store.startBotVoice() }
                            } label: {
                                CDSIcon(symbol: "Phone", size: 18)
                                    .offset(y: callHovered && !reducedMotion ? -1 : 0)
                                    .scaleEffect(callHovered && !reducedMotion ? 1.06 : 1)
                                    .rotationEffect(.degrees(callHovered && !reducedMotion ? -8 : 0))
                                    .animation(reducedMotion ? nil : .spring(response: 0.32, dampingFraction: 0.58), value: callHovered)
                                    .frame(width: callWidth, height: 28)
                            }
                                .buttonStyle(SidebarButtonStyle())
                                .onHover { callHovered = $0 }
                                .disabled(!(store.botVoice?.active == true || store.canStartBotVoice || store.isBotHomePage && store.isConnected && !store.botSetupOpening && !store.companionInCall && !store.isDictating))
                                .foregroundStyle(store.botVoice?.active == true ? Theme.clay : Theme.secondary)
                                .help(InterfaceLanguage.text(label)).accessibilityLabel(InterfaceLanguage.text(label))
                                .accessibilityIdentifier("bot.voice.start")
                        } else { SidebarToggleButton() }
                        Spacer(minLength: 0)
                    }.offset(y: 1)
                }
            }.frame(width: chromeWidth, height: 46)
        }
        .frame(width: rail.size.width, height: rail.size.height, alignment: .topLeading)
        .background(alignment: .topLeading) {
            ZStack {
                if store.mode == .bot { Theme.sidebar }
                else { WorkspaceSidebarMaterial() }
            }
            .frame(width: rail.size.width, height: rail.size.height)
            .allowsHitTesting(false)
        }
        .background {
            SidebarRailProjectionBridge(geometry: railGeometry, width: rail.size.width, chrome: chromeWidth)
                .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .trailing) {
            SidebarResizeHandle(width: $preferredWidth, maximum: maximum, expanded: store.sidebarVisible,
                interactive: store.mode != .bot && interactive && store.sidebarVisible,
                onResize: onResize, onVisibilityChange: store.setSidebarVisible, onToggle: store.toggleSidebar)
                .frame(width: 12).offset(x: 6)
                .allowsHitTesting(store.mode != .bot && store.sidebarVisible)
        }
        .contentShape(SidebarHitRegion(railWidth: rail.size.width, chromeWidth: chromeWidth))
        // Layout already supplies the live interpolated width. Descendants
        // must use that value directly instead of starting another spring.
        .transaction { $0.animation = nil }
        }
    }
}

/// AppKit supplies the sidebar material under the transparent WKWebView.
private struct WorkspaceSidebarMaterial: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        WorkspaceSidebarEffect()
            .overlay {
                // The veil puts light material near the reference gray and
                // keeps a bright background from washing out dark appearance.
                colorScheme == .dark ? Color.black.opacity(0.51) : Color.white.opacity(0.34)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct WorkspaceSidebarEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> Backdrop {
        let view = Backdrop()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: Backdrop, context: Context) {}

    final class Backdrop: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The titlebar shares Chat/Code's geometry; the compact Bot body occupies only
/// the rail. The remaining transparent area belongs to the workspace below it.
private struct SidebarHitRegion: Shape {
    var railWidth: CGFloat
    let chromeWidth: CGFloat
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addRect(CGRect(x: 0, y: 0, width: chromeWidth, height: 46))
            path.addRect(CGRect(x: 0, y: 46, width: railWidth, height: max(0, rect.height - 46)))
        }
    }
}
/// Only this small bridge updates per layout frame; rows keep their snapshot.
private struct SidebarRailProjectionBridge: NSViewRepresentable {
    let geometry: SidebarRailGeometry
    let width: CGFloat, chrome: CGFloat
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); view.setAccessibilityElement(false); return view
    }
    func updateNSView(_ view: NSView, context: Context) { geometry.project(rail: width, chrome: chrome) }
}
struct SidebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ReferenceButtonStyle(radius:7).makeBody(configuration:configuration) }
}

