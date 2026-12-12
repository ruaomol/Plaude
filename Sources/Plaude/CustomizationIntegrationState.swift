import Foundation
import PiKit

/// Native connector/plugin projections shared across page mounts. Credentials
/// are accepted only by the pending transaction, never stored in this snapshot.
@MainActor final class CustomizationIntegrationState: ObservableObject {
    typealias Loader = CustomizationCatalogCache.Loader
    @Published private(set) var profileID = ""
    @Published private(set) var kind = "connector"
    @Published private(set) var discover = false
    @Published var query = ""
    @Published var source = "all"
    @Published var category = "all"
    @Published var sort = "relevance"
    @Published var page = 1
    @Published private(set) var pages = 1
    @Published private(set) var total = 0
    @Published private(set) var items: [JSON] = []
    @Published private(set) var discovery: JSON = .object([:])
    @Published private(set) var loading = true
    @Published private(set) var refreshing = false
    @Published var error: String?
    @Published private(set) var notice = ""
    @Published private(set) var runtimeNotice = ""
    @Published private(set) var detailID: String?
    @Published private(set) var detailData: JSON = .null
    @Published private(set) var detailLoading = false
    @Published var detailError: String?
    @Published private(set) var formOperation: String?
    @Published var actionID: String?
    @Published var mutating = false
    var flowID: UUID?
    var confirmationID: UUID?
    var transaction: JSON?
    var trialPending = false
    var cache: CustomizationCatalogCache
    var loader: Loader
    private var readID = UUID(), detailReadID = UUID()
    private var displayedKey = ""
    private var revision = 0
    private var connectorTests:[String:(revision:String,result:JSON)] = [:]
    init(cache: CustomizationCatalogCache, loader: @escaping Loader = { operation, fields, timeout in
        try await DesktopBridge.call(operation, fields: fields, timeout: timeout)
    }) { self.cache = cache; self.loader = loader }
    var ownerKey: String { profileID + ":" + kind + ":" + String(discover) }
    var requestKey: String {
        JSON.object(["owner":.string(ownerKey),"query":.string(query),"source":.string(source),"category":.string(category),"sort":.string(sort),"page":.number(Double(page))]).pretty
    }
    var currentItems: [JSON] { displayedKey == requestKey ? items : [] }
    var hasCurrentResults: Bool { displayedKey == requestKey }
    var scope: String { kind == "plugin" ? "插件" : "连接器" }
    func select(profile: String, kind target: String, discover scope: Bool) {
        guard profileID != profile || kind != target || discover != scope else { return }
        readID = UUID(); detailReadID = UUID()
        profileID = profile; kind = target; discover = scope
        query = ""; source = "all"; category = "all"; sort = "relevance"; page = 1
        items = []; displayedKey = ""; total = 0; pages = 1; discovery = .object([:])
        loading = true; refreshing = false; error = nil; notice = ""; runtimeNotice = ""
        closeDetail()
    }
    private var fields: [String: JSON] {
        ["profile":.string(profileID),"action":.string(kind == "plugin" ? "plugins":"connectors"),"discover":.bool(discover),
         "query":.string(query),"source":.string(source),"category":.string(category),"sort":.string(sort),"page":.number(Double(page)),"cachedOnly":.bool(true)]
    }
    func load(revision: Int, force: Bool = false) async {
        guard !Task.isCancelled, !profileID.isEmpty else { return }
        self.revision = revision
        let request = UUID(); readID = request
        let owner = ownerKey, key = requestKey, profile = profileID, fields = fields
        error = nil
        if force { cache.allowRetry(profile: profile) }
        if let value = cache.cached("customizations", fields: fields, revision: revision, maxAge: .infinity) {
            apply(value); displayedKey = key; loading = false
        } else { loading = currentItems.isEmpty }
        defer { if readID == request { loading = false; refreshing = false } }
        if !query.isEmpty && loading {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        func current() -> Bool { !Task.isCancelled && readID == request && ownerKey == owner && requestKey == key }
        do {
            let value = try await cache.value("customizations", fields: fields, revision: revision, force: force, timeout: 20)
            guard current() else { return }
            apply(value); displayedKey = requestKey; loading = false
            if discover && (force || value["refreshNeeded"] == .bool(true)) {
                refreshing = true
                let updated = try await cache.refresh("customizations", fields: fields, revision: revision, force: force, timeout: 30)
                guard current() else { return }
                apply(updated); displayedKey = requestKey
            }
        } catch { if !Task.isCancelled, readID == request, ownerKey == owner { self.error = error.localizedDescription } }
    }
    private func apply(_ value: JSON) {
        items = value["items"].array
        total = value["total"].integer ?? items.count
        pages = max(1,value["pages"].integer ?? 1); page = max(1,value["page"].integer ?? page)
        discovery = value["discovery"].isNull ? .object([:]) : value["discovery"]
        notice = value["notice"].string
    }
    func entry(_ id: String) -> JSON? {
        currentItems.first { $0["id"].string == id } ?? (detailID == id && !detailData["entry"].isNull ? detailData["entry"] : nil)
    }
    @discardableResult func openDetail(_ id: String, form: String? = nil) async -> Bool {
        guard !mutating, !Task.isCancelled, id == "__custom__" || entry(id) != nil else { return false }
        let request = UUID(); detailReadID = request
        let owner = ownerKey, profile = profileID, kind = kind
        detailID = id; detailData = .null; detailLoading = true; detailError = nil; formOperation = form
        defer { if detailReadID == request { detailLoading = false } }
        do {
            let result = try await loader("customizations",["profile":.string(profile),"action":.string("details"),"kind":.string(kind),"name":.string(id)],40)
            guard !Task.isCancelled, ownerKey == owner, detailReadID == request, detailID == id else { return false }
            detailData = result["detail"].isNull ? result : result["detail"]
            applyConnectorTest(id)
            return true
        } catch {
            if !Task.isCancelled, ownerKey == owner, detailReadID == request { detailError = error.localizedDescription }
            return false
        }
    }
    func recordConnectorTest(_ id:String,result:JSON) {
        guard kind == "connector", !result["revision"].string.isEmpty else { return }
        if connectorTests.count>=32 {connectorTests.removeAll()}
        connectorTests[profileID+":"+id] = (result["revision"].string,result)
        applyConnectorTest(id)
    }
    func recordRuntime(_ result:JSON) {
        let runtime = result["runtime"]
        runtimeNotice = runtime["status"].string == "applied" ? "" : runtime["message"].string
    }
    var combinedNotice:String { [notice,runtimeNotice].filter { !$0.isEmpty }.joined(separator:"\n") }
    private func applyConnectorTest(_ id:String) {
        guard kind == "connector", detailID == id, let test=connectorTests[profileID+":"+id],
              test.revision == detailData["revision"].string, case .object(var detail) = detailData else { return }
        detail["tools"] = test.result["tools"]; detail["connectionTested"] = .bool(true)
        if case .object(var entry) = detail["entry"] {
            entry["status"] = test.result["status"];detail["entry"] = .object(entry)
        }
        detailData = .object(detail)
    }
    func closeDetail() {
        detailReadID = UUID(); detailID = nil; detailData = .null
        detailLoading = false; detailError = nil; formOperation = nil
    }
    func closeForm() { formOperation = nil; detailError = nil }
    func merge(_ entry: JSON, replacing id: String) {
        guard !entry["id"].string.isEmpty else { return }
        if let index = items.firstIndex(where: { $0["id"].string == id || $0["id"].string == entry["id"].string }) { items[index] = entry }
        if detailID == id {
            if case .object(var data) = detailData { data["entry"] = entry; detailData = .object(data) }
        }
    }
    var detailSnapshot: JSON {
        guard let id = detailID else { return .null }
        var value: [String: JSON]
        if case .object(let data) = detailData { value = data } else { value = [:] }
        value["id"] = .string(id); value["kind"] = .string(kind)
        value["loading"] = .bool(detailLoading); value["error"] = .string(detailError ?? "")
        value["busy"] = .bool(mutating || actionID != nil)
        value["notice"] = .string(runtimeNotice)
        if let formOperation {
            value["formOperation"] = .string(formOperation)
            if case .object(var form) = value["form"] { form["error"] = .string(detailError ?? ""); value["form"] = .object(form) }
        }
        else { value.removeValue(forKey:"form") }
        return .object(value)
    }
    var discoverySnapshot: JSON {
        var value: [String: JSON]
        if case .object(let data) = discovery { value = data } else { value = [:] }
        value["source"] = .string(source); value["category"] = .string(category); value["sort"] = .string(sort)
        return .object(value)
    }
}

extension JSON {
    var customizationObject: Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self),options:[.fragmentsAllowed])) ?? NSNull()
    }
}
