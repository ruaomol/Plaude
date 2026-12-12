import Foundation
import Combine
import PiKit

struct ClawdBackgroundTask:Identifiable,Equatable {
    let id:String
    let parentID:String
    let callLifetime:String
    let callEnded:Bool
    let sessionID:String
    let admissionID:String
    let inputID:String
    let title:String
    let status:String
    let result:String
    let controlError:String
    let workspace:String
    let announced:Bool
    let createdAt:Double
    let revision:Int
    var deliveryID:String { id+"/"+inputID+"/"+admissionID }
    func belongs(to session:String,lifetime:String)->Bool {
        !lifetime.isEmpty && parentID == session && callLifetime == lifetime && !callEnded
    }
    var active:Bool { !["completed","cancelled","error"].contains(status) }
    var needsAttention:Bool { status == "waiting" || status == "unknown" }
    var statusLabel:String {
        switch status {
        case "completed": return "已完成"
        case "cancelled": return "已停止"
        case "error": return "未完成"
        case "waiting": return "需要确认"
        case "unknown": return "需要检查"
        case "submitting": return "正在提交"
        case "cancelling": return "正在停止"
        default: return "进行中"
        }
    }
    init(_ json:JSON) {
        id=json["id"].string;parentID=json["parentID"].string;sessionID=json["sessionID"].string;title=json["title"].string
        callLifetime=json["callLifetime"].string;callEnded=json["callEnded"] == .bool(true)
        admissionID=json["admissionID"].string
        inputID=json["inputID"].string
        status=json["status"].string;result=json["result"].string;workspace=json["workspace"].string
        controlError=json["controlError"].string.isEmpty ? json["browserCleanupError"].string:json["controlError"].string
        announced=json["announced"] == .bool(true)
        revision=json["revision"].integer ?? 0
        if case .number(let value)=json["createdAt"] { createdAt=value } else { createdAt=0 }
    }
}

/// A projection of native admission receipts. This never executes model work;
/// background agents and their durable lifetimes stay in the Pi owner.
@MainActor final class ClawdCallTasks:ObservableObject {
    @Published private(set) var items:[ClawdBackgroundTask]=[]
    @Published private(set) var error:String?
    @Published private(set) var controlErrors:[String:String]=[:]
    @Published var selectedID:String?
    @Published private(set) var openingID:String?
    @Published private(set) var openingError:String?
    private(set) var openingErrorID:String?
    var onOpenMainWindow:(()->Void)?
    private let store:AppStore
    private var loop:Task<Void,Never>?
    private var working=false
    private var acknowledgements=Set<String>()
    private var subscriptions=Set<AnyCancellable>()
    private var unannounced:[ClawdBackgroundTask] { items.filter { !$0.active && !$0.callEnded && !$0.announced && !acknowledgements.contains($0.deliveryID) } }
    func pending(session:String,lifetime:String)->[ClawdBackgroundTask] {
        unannounced.filter { $0.belongs(to:session,lifetime:lifetime) }
    }
    var running:Bool { items.contains { $0.active && !$0.needsAttention } }
    var unread:Bool { !unannounced.isEmpty || items.contains(where:\.needsAttention) }
    init(store:AppStore) {
        self.store=store
        store.$callTaskControlErrors.sink { [weak self] in self?.controlErrors=$0 }.store(in:&subscriptions)
        store.$callBackgroundTasks.removeDuplicates().sink { [weak self] next in
            guard let self else { return }
            self.items=next
            let ids=Set(next.map(\.id))
            if let selected=self.selectedID,!ids.contains(selected) { self.selectedID=nil }
            if let failed=self.openingErrorID,!ids.contains(failed) { self.openingErrorID=nil;self.openingError=nil }
            self.acknowledgements.formIntersection(Set(next.map(\.deliveryID)))
        }.store(in:&subscriptions)
        store.$isConnected.removeDuplicates().sink { [weak self] connected in
            self?.loop?.cancel()
            guard connected else {
                self?.store.callTaskObservationGeneration &+= 1;self?.store.callTaskControlIDs=[:]
                self?.items=[];self?.store.callBackgroundTasks=[];self?.store.callTaskOpeningID=nil;self?.store.callTaskOpenError = .null;self?.selectedID=nil;self?.acknowledgements=[];return
            }
            self?.loop=Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refresh()
                    do { try await Task.sleep(for:.seconds(2)) } catch { return }
                }
            }
        }.store(in:&subscriptions)
    }
    func refresh() async {
        guard !working,store.canObserveCallTasks else { return }
        working=true;defer { working=false }
        let profile=store.profile,generation=store.callTaskObservationGeneration
        do {
            let result=try await store.callTaskBridge()
            guard profile == store.profile,store.canObserveCallTasks,generation == store.callTaskObservationGeneration else { return }
            try await store.applyCallTaskSnapshot(result,generation:generation)
            error=nil
        } catch { self.error=error.localizedDescription }
    }
    func acknowledge(_ task:ClawdBackgroundTask) {
        let id=task.id
        guard unannounced.contains(where: { $0.deliveryID == task.deliveryID && $0.status == task.status && $0.result == task.result }) else { return }
        guard acknowledgements.insert(task.deliveryID).inserted else { return }
        Task {
            do { _ = try await store.callTaskBridge(action:"ack",id:id,admission:task.admissionID,input:task.inputID);await refresh() }
            catch { acknowledgements.remove(task.deliveryID);self.error=error.localizedDescription }
        }
    }
    func stop(_ item:ClawdBackgroundTask) {
        guard items.contains(where:{ $0.id == item.id }),store.isCallTaskAvailable(item) else { return }
        _ = store.stopCallTask(item)
    }
    func endCall(lifetime:String,profile:String) {
        Task {
            do {
                _ = try await store.callTaskBridge(action:"end_call",id:lifetime,requestProfile:profile)
                await refresh()
            } catch { self.error=error.localizedDescription }
        }
    }
    func open(_ item:ClawdBackgroundTask) {
        guard openingID == nil,items.contains(where:{ $0.id == item.id }),store.isCallTaskAvailable(item) else { return }
        openingID=item.id;openingError=nil;openingErrorID=nil
        store.callTaskOpeningID=item.id;store.callTaskOpenError = .null
        let profile=store.profile
        Task {
            defer { openingID=nil;if store.callTaskOpeningID == item.id { store.callTaskOpeningID=nil } }
            do {
                try await store.revealCallTask(item)
                guard profile == store.profile else { return }
                onOpenMainWindow?()
            } catch {
                openingError=error.localizedDescription;openingErrorID=item.id
                if profile == store.profile { store.callTaskOpenError = .object(["id":.string(item.id),"message":.string(error.localizedDescription)]) }
            }
        }
    }
}

/// Trusted native records, rather than model-provided session IDs, own every
/// clickable task in the transcript. Tool completion remains distinct from worker completion.
enum ClawdTaskPresentation {
    static func widget(for item:TranscriptItem,rows:[JSON])->JSON? {
        guard item.kind == .tool,item.toolName == "start_background_task" || item.toolName == "tool_call" else { return nil }
        let output=item.text+item.content.map(\.pretty).joined()
        let matches=rows.filter { !$0["id"].string.isEmpty && output.contains($0["id"].string) }
        guard !matches.isEmpty else { return nil }
        return .object(["type":.string("background_tasks"),"items":.array(matches)])
    }
}

extension AppStore {
    func callTaskPresentationRows()->[JSON] {
        return callBackgroundTasks.filter { $0.parentID == sessionID || $0.sessionID == sessionID }.map { task in
            let row=task.status == "running" ? companionConversation(task.sessionID):nil
            return .object(["id":.string(task.id),"sessionID":.string(task.sessionID),"parentID":.string(task.parentID),
                "title":.string(task.title),"status":.string(task.status),"statusLabel":.string(task.statusLabel),
                "result":.string(task.result),"summary":.string(ClawdReplyStream.bubbleText(task.result)),"activity":.string(task.status == "running" ? row?.activity.detail ?? "":""),
                "opening":.bool(callTaskOpeningID == task.id),"openError":callTaskOpenError["id"].string == task.id ? callTaskOpenError["message"]:.string("")])
        }
    }
}
