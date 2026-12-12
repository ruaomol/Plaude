import SwiftUI

/// A stable vertical rail. Functional flyouts belong to their actual controls;
/// opening one never changes this window's width or replaces its character.
@MainActor struct ClawdCallSideIslandView:View {
    @ObservedObject var call:ClawdCallController
    @ObservedObject var presentation:ClawdCallIslandPresentation
    @ObservedObject private var share:ClawdScreenShare
    @Environment(\.plaudeReduceMotion) private var reduced
    init(call:ClawdCallController,presentation:ClawdCallIslandPresentation) {
        self.call=call;self.presentation=presentation;share=call.screenShare
    }
    private var enabled:Bool { call.phase == .connected && !call.assistantEnding }
    private var clock:String { String(format:"%02d:%02d",call.elapsed/60,call.elapsed%60) }
    private func label(_ key:String)->String { InterfaceLanguage.text(key) }
    var body:some View {
        GeometryReader { geometry in
            let margin=ClawdCallIslandLayout.margin
            let width=max(0,geometry.size.width-margin*2),height=max(0,geometry.size.height-margin*2)
            let reveal=min(1,max(0,(geometry.size.height-ClawdCallSideIslandLayout.compactHeight)/max(1,presentation.sideHoverHeight-ClawdCallSideIslandLayout.compactHeight)))
            let characterY=presentation.sideCharacterY ?? height/2
            ZStack(alignment:.top) {
                railContent(reveal:reveal).frame(width:52,height:height)
                    .position(x:width/2,y:characterY)
            }.frame(width:width,height:height)
                .clipShape(RoundedRectangle(cornerRadius:24,style:.continuous))
                .background { ClawdIslandChrome(cornerRadius:24) }
                .overlay { character.position(x:width/2,y:characterY) }
                .padding(margin)
                .onHover(perform:presentation.setHovered)
        }.accessibilityElement(children:.contain).accessibilityIdentifier("clawd.island.side")
    }
    private func railContent(reveal:CGFloat)->some View {
        // Keep control centers tied to their flyout anchors; no second scale
        // animation or nested pills during the rail's native expansion.
        let eased = reduced ? Double(reveal) : Double(reveal * reveal * (3 - 2 * reveal))
        return ZStack {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            VStack(spacing:4) {
                control("Screenshare",title:"管理屏幕共享",tray:.sharing,id:"sharing")
                control(call.microphoneMuted ? "MicrophoneSlash":"Microphone",title:call.microphoneMuted ? "取消静音":"静音",selected:call.microphoneMuted,id:"microphone",disabled:!enabled,action:call.toggleMicrophone)
                control(call.speakerControlMuted ? "SpeakerSlash":"Speaker",title:call.speakerTitle,selected:call.speakerControlMuted,id:"speaker",disabled:!call.active,action:call.toggleSpeaker)
            }.frame(width: 38, height:104)
                .offset(y: -78 + (reduced ? 0 : (1 - eased) * 13))
                .opacity(eased).allowsHitTesting(presentation.expanded && reveal>0.9).accessibilityHidden(!presentation.expanded || reveal<0.9)
            VStack(spacing:4) {
                ClawdCallTasksButton(tasks:call.tasks,owner:call,selected:presentation.tray == .tasks,controlSize:32) { presentation.toggle(.tasks) }
                    .background(ClawdCallSideAnchor(tray:.tasks,presentation:presentation))
                control("Headphones",title:"音乐播放器",tray:.music,id:"music")
                control("ArrowOutSquare",title:"返回通话",id:"return") { presentation.returnToConversation(call:call) }
            }.frame(width: 38, height:104)
                .offset(y: 78 - (reduced ? 0 : (1 - eased) * 13))
                .opacity(eased).allowsHitTesting(presentation.expanded && reveal>0.9).accessibilityHidden(!presentation.expanded || reveal<0.9)
        }.frame(maxHeight:.infinity).accessibilityElement(children:.contain)
    }
    private var character:some View {
        let state=ClawdCallSideArtwork.state(activity:call.activity,speaking:call.speaking,background:call.backgroundWorking,opening:share.opening)
        let artwork = ClawdCallSideArtwork.presentation(character: call.character, sharing: presentation.sharing,
            edge: presentation.edge, activity: call.activity, motion: state)
        return Button(action:presentation.activateCharacter) {
            OriginalClawdSVG(url:artwork.url,viewport:artwork.viewport,reduceMotion:reduced,
                face:call.expression.asset.map { ClawdAssets.directory.appendingPathComponent($0) },transitionDuration:0.18,expressive:true,
                pose:artwork.pose)
                .frame(width:44,height:44).allowsHitTesting(false)
        }.buttonStyle(CallPaperButton())
            .overlay { ClawdCallIslandDragHandle(presentation:presentation).accessibilityHidden(true) }
            .overlay(alignment:.topTrailing) {
                if call.hasPendingDecision { CDSIcon(symbol:call.decisionSymbol,size:11).foregroundStyle(Theme.text).allowsHitTesting(false) }
            }
            .background(ClawdCallSideAnchor(tray:.actions,presentation:presentation))
            .accessibilityLabel(label(call.hasPendingDecision ? call.decisionLabel:"通话控制"))
            .accessibilityValue((call.character.map { $0.displayName + ", " } ?? "") + clock+(call.microphoneMuted ? ", "+label("静音"):""))
            .accessibilityIdentifier("clawd.island.character")
            .accessibilityHint(label("点击查看通话控制，拖动小螃蟹可移到屏幕顶部或左右侧边"))
    }
    private func control(_ symbol:String,title:String,tray:ClawdCallIslandPresentation.Tray,id:String)->some View {
        control(symbol,title:title,selected:presentation.tray == tray || (tray == .sharing && presentation.sharing),id:id) { presentation.toggle(tray) }
            .background(ClawdCallSideAnchor(tray:tray,presentation:presentation))
    }
    private func control(_ symbol:String,title:String,selected:Bool=false,id:String,disabled:Bool=false,action:@escaping()->Void)->some View {
        CallIslandControl(symbol: symbol, title: title, selected: selected, id: id, side: true, action: action)
            .disabled(disabled)
    }
}
