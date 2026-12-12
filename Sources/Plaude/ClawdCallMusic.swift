import SwiftUI
import PiKit

enum ClawdMusicMotion:String,CaseIterable {
    case starting,listening,paused,switching,volume
    var asset:String { "clawd-music-\(rawValue).svg" }
}

/// Native controls and spoken requests observe the same original Pi player.
@MainActor final class ClawdCallMusic:ObservableObject {
    @Published private(set) var title=""
    @Published private(set) var artist=""
    @Published private(set) var playing=false
    @Published private(set) var paused=false
    @Published private(set) var volume=55.0
    @Published private(set) var busy=false
    @Published private(set) var callActive=false
    @Published private(set) var error:String?
    @Published private(set) var adjustingVolume=false
    @Published private(set) var gestureVolume:Double?
    @Published private(set) var motion=ClawdMusicMotion.paused
    private var motionUntil=Date.distantPast
    private var actionID=""
    private var trackID=""
    private var pendingVolume:Double?
    private var volumePump:Task<Void,Never>?
    private let request:([String:JSON]) async throws->JSON
    private var monitor:Task<Void,Never>?
    private var reading=false
    private var revision=UUID()
    private var ducked=false
    private var sendingDuck=false
    private var lastDuck=Date.distantPast
    private var stoppingTask:Task<Void,Never>?
    var onDucked:((Bool)->Void)?
    var hasTrack:Bool { !title.isEmpty }
    var audible:Bool { hasTrack && playing && !paused }
    func animation(at time:Date)->ClawdMusicMotion {
        if adjustingVolume { return .volume }
        if time<motionUntil { return motion }
        return audible ? .listening:.paused
    }
    init(request:@escaping([String:JSON]) async throws->JSON) { self.request=request }
    func beginCall() { callActive=true;start() }
    func start() {
        guard monitor == nil else { return }
        monitor=Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
        }
    }
    func stop() {
        monitor?.cancel();monitor=nil;volumePump?.cancel();volumePump=nil;pendingVolume=nil
        adjustingVolume=false;gestureVolume=nil
        guard callActive else { return }
        callActive=false;revision=UUID();let version=revision
        busy=true;setDucked(false,force:true)
        let prior=stoppingTask,requestID=UUID().uuidString
        // Hangup is a lifecycle control, so it must bypass the ordinary busy
        // button guard. Older action/status replies cannot resurrect playback.
        stoppingTask=Task {
            await prior?.value
            defer { if version == revision { busy=false } }
            for attempt in 0..<3 {
                do {
                    let result=try await request(["action":.string("stop"),"requestID":.string(requestID)])
                    if result["ok"] == .bool(false) { throw RPCError(result["error"].string) }
                    if version == revision { apply(result) }
                    return
                } catch {
                    if attempt == 2 { if version == revision { self.error=error.localizedDescription };return }
                    try? await Task.sleep(for:.milliseconds(200*(attempt+1)))
                }
            }
        }
    }
    func refresh() async {
        guard !reading,!busy else { return }
        reading=true;defer { reading=false }
        let version=revision
        do {
            let value=try await request(["action":.string("status")])
            if version == revision { apply(value) }
        } catch { if version == revision { self.error=error.localizedDescription } }
    }
    func perform(_ action:String,volume:Double?=nil) {
        guard callActive,!busy else { return }
        cue(action)
        revision=UUID();let version=revision;busy=true;error=nil
        var fields:[String:JSON]=["action":.string(action),"requestID":.string(UUID().uuidString)]
        if let volume { fields["volume"] = .number(min(100,max(0,volume.rounded()))) }
        Task {
            await stoppingTask?.value
            guard version == revision,callActive else { return }
            defer { if version == revision { busy=false } }
            do {
                let result=try await request(fields)
                if version == revision { apply(result) }
            } catch { if version == revision { self.error=error.localizedDescription } }
        }
    }
    func adjustVolume(_ value:Double,editing:Bool) {
        adjustingVolume=editing;gestureVolume=value;motion = .volume;motionUntil = .now.addingTimeInterval(0.85)
        pendingVolume=value
        guard volumePump == nil else { return }
        volumePump=Task {
            while let value=pendingVolume {
                if !busy { pendingVolume=nil;perform("volume",volume:value) }
                do { try await Task.sleep(for:.milliseconds(120)) } catch { break }
            }
            volumePump=nil
            if !adjustingVolume { gestureVolume=nil }
        }
    }
    private func cue(_ action:String) {
        switch action {
        case "next": motion = .switching
        case "play","resume","replay": motion = .starting
        case "volume": motion = .volume
        default: return
        }
        motionUntil = .now.addingTimeInterval(action == "volume" ? 0.85:1.05)
    }
    func setDucked(_ value:Bool,force:Bool=false) {
        let changed=ducked != value
        ducked=value
        if changed || force { onDucked?(value) }
        guard !sendingDuck,(force || changed || (value && Date.now.timeIntervalSince(lastDuck)>2)) else { return }
        sendingDuck=true;lastDuck = .now
        Task {
            _ = try? await request(["action":.string("duck"),"ducked":.bool(value)])
            sendingDuck=false
            if ducked != value { setDucked(ducked,force:true) }
        }
    }
    private func apply(_ value:JSON) {
        guard !value.isNull else { return }
        if value["ok"] == .bool(false) { error=value["error"].string;return }
        let previous=trackID,wasAudible=audible
        trackID=value["track"]["id"].string
        title=value["track"]["name"].string;artist=value["track"]["artist"].string
        playing=value["playing"] == .bool(true);paused=value["paused"] == .bool(true)
        if !trackID.isEmpty,trackID != previous { cue(previous.isEmpty ? "play":"next") }
        else if audible && !wasAudible { cue("resume") }
        if !value["musicActionID"].string.isEmpty,value["musicActionID"].string != actionID {
            actionID=value["musicActionID"].string
            if case .number(let at)=value["musicActionAt"],Date.now.timeIntervalSince1970-at<1.8 { cue(value["musicAction"].string) }
        }
        if (paused || !playing) && motion != .volume { motionUntil = .distantPast }
        if case .number(let volume)=value["volume"] { self.volume=min(100,max(0,volume)) }
        error=value["error"].string.isEmpty ? nil:value["error"].string
    }
}

/// Five distinct new poses; only confirmed playback loops the listening gesture.
/// One-shot cues are timed from native action receipts, including spoken controls.
@MainActor struct ClawdMusicCharacter:View {
    @ObservedObject var music:ClawdCallMusic
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    let reduced:Bool
    var character:CompanionCallCharacter?
    var body:some View {
        TimelineView(.animation(minimumInterval:0.1,paused:reduced)) { timeline in
            let pose=reduced ? (music.audible ? ClawdMusicMotion.listening:.paused):music.animation(at:timeline.date)
            let url=character?.artwork(pose.asset) ?? ClawdAssets.directory.appendingPathComponent(pose.asset)
            let barTint = character == nil && skinState.active != .plaude ? skinState.active.bubbleAccent : Theme.secondary
            ZStack {
                if reduced { StaticClawdSVG(url:url,viewport:"-4 1 26 17") }
                else { OriginalClawdSVG(url:url,viewport:"-4 1 26 17",reduceMotion:false,transitionDuration:0.18) }
                if pose == .volume {
                    let level=music.gestureVolume ?? music.volume
                    HStack(alignment:.bottom,spacing:1.5) {
                        ForEach(0..<5) { index in
                            Rectangle().fill(barTint.opacity(level>=Double(index*20+1) ? 0.78:0.14)).frame(width:2,height:CGFloat(3+index*2))
                        }
                    }.offset(x:44,y:-4).transition(.opacity)
                }
            }
        }.accessibilityHidden(true)
    }
}

@MainActor struct ClawdCallMusicShelf:View {
    @ObservedObject var music:ClawdCallMusic
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    var layout=ClawdCallPanelLayout.standard
    @ViewState private var draftVolume=55.0
    @ViewState private var adjusting=false
    @Environment(\.plaudeReduceMotion) private var reduced
    var body:some View {
        Group {
            if layout == .strip { strip }
            else { standard }
        }.onAppear { draftVolume=music.volume;music.start() }
            .onChange(of:music.volume) { _,value in if !adjusting { draftVolume=value } }
            .onChange(of:draftVolume) { _,value in
                if adjusting || abs(value-music.volume)>=0.5 { music.adjustVolume(value,editing:adjusting) }
            }
    }
    private var standard:some View {
        VStack(alignment:.leading,spacing:0) {
            Spacer(minLength:0)
            VStack(spacing:7) {
                Text(music.hasTrack ? music.title:InterfaceLanguage.text("还没有播放"))
                    .font(Theme.serif(18)).foregroundStyle(music.hasTrack ? Theme.text:Theme.quiet)
                    .multilineTextAlignment(.center).lineLimit(2).contentTransition(.opacity)
                    .accessibilityIdentifier("clawd.music.title")
                if !music.artist.isEmpty { Text(music.artist).font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1).multilineTextAlignment(.center) }
            }.frame(maxWidth:.infinity).animation(reduced ? nil:.easeInOut(duration:0.2),value:music.title)
            Spacer(minLength:18)
            playback.frame(maxWidth:.infinity).padding(.bottom,18)
            volume.frame(maxWidth:230).frame(maxWidth:.infinity)
            ClawdCallWaterline(state:.thinking,level:0,reduced:reduced).frame(width:20,height:16).opacity(music.busy ? 1:0).frame(maxWidth:.infinity).padding(.top,10)
        }
    }
    private var strip:some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text(music.hasTrack ? music.title:InterfaceLanguage.text("还没有播放"))
                        .font(Theme.sans(13,weight:.medium)).foregroundStyle(music.hasTrack ? Theme.text:Theme.quiet).lineLimit(1).help(music.title)
                        .accessibilityIdentifier("clawd.music.title")
                    if !music.artist.isEmpty { Text(music.artist).font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(1) }
                }.frame(maxWidth:.infinity,alignment:.leading)
                playback
            }
            volume
            if let error=music.error { Text(error).font(Theme.sans(11)).foregroundStyle(Theme.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }
    private var playback:some View {
        HStack(spacing:layout == .strip ? 2:24) {
            musicButton("ArrowCounterClockwise",label:"重播",id:"replay") { music.perform("replay") }
            musicButton(music.audible ? "Pause":"Play",label:music.audible ? "暂停":"播放",id:"toggle",size:22) { music.perform(music.playing ? "toggle":"resume") }
            musicButton("Fastforward",label:"下一首",id:"next") { music.perform("next") }
        }.disabled(!music.callActive || music.busy || !music.hasTrack)
    }
    private var volume:some View {
        HStack(spacing:10) {
            CDSIcon(symbol:"Speaker",size:14).foregroundStyle(Theme.quiet)
            Slider(value:$draftVolume,in:0...100,onEditingChanged:{ editing in
                adjusting=editing;music.adjustVolume(draftVolume,editing:editing)
            }).tint(skinState.active == .plaude ? Theme.secondary : skinState.active.bubbleAccent).controlSize(.mini)
                .accessibilityLabel(InterfaceLanguage.text("音乐音量")).accessibilityIdentifier("clawd.music.volume")
            Text("\(Int(draftVolume))").font(Theme.sans(10)).monospacedDigit().foregroundStyle(Theme.quiet).frame(width:24,alignment:.trailing)
        }.disabled(!music.callActive || music.busy && !adjusting)
    }
    private func musicButton(_ symbol:String,label:String,id:String,size:CGFloat=17,rotated:Bool=false,action:@escaping()->Void)->some View {
        Button(action:action) { CDSIcon(symbol:symbol,size:size).rotationEffect(.degrees(rotated ? 180:0)).frame(width:30,height:32) }
            .buttonStyle(ClawdCallControlStyle()).accessibilityLabel(InterfaceLanguage.text(label)).accessibilityIdentifier("clawd.music."+id)
    }
}
