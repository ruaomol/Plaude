import AppKit
import Contacts

/// Resolves requested contacts locally and hands drafts and calls to macOS.
@MainActor
enum PiriCommunication {
    static func handle(_ args: [String: Any], valid: () -> Bool,
                       onOpened: (@MainActor (NSRunningApplication) -> Void)? = nil) async -> PiToolResult {
        do {
            try check(valid)
            let request = try Request(args)
            let contact: Contact?
            if let lookup = request.lookup { contact = try await find(lookup, valid: valid) }
            else { contact = nil }
            try check(valid)

            if request.action == .findContact {
                guard let contact else { throw Failure("请指定要查找的联系人。") }
                if request.field == .name { return .init(text: "在通讯录找到了：\(contact.displayName)。") }
                guard !contact.details.isEmpty else { throw Failure("通讯录没有保存这位联系人的对应信息。") }
                let lines = contact.details.prefix(20).map { "［\($0.label)］\($0.value)" }
                let details = lines.joined(separator: "\n") + (contact.details.count > lines.count ? "\n（仅显示前 20 条）" : "")
                return .init(text: "通讯录 · \(contact.displayName)\n\(details)")
            }

            let target: String
            if let contact {
                target = try endpoint(contact.details, action: request.action)
            } else if let recipient = request.recipient, let direct = normalized(recipient, for: request.action) {
                target = direct
            } else {
                throw Failure("请提供确切的收件地址或电话号码。")
            }
            let name = contact?.displayName ?? target

            switch request.action {
            case .composeMessage:
                let items = [(request.text ?? "") as NSString]
                guard let service = NSSharingService(named: .composeMessage) else {
                    throw Failure("macOS「信息」的撰写服务不可用。")
                }
                service.recipients = [target]
                guard service.canPerform(withItems: items) else {
                    throw Failure("macOS「信息」无法接受这个草稿。")
                }
                service.perform(withItems: items)
                return .init(text: "已请求 macOS 打开给「\(name)」的信息草稿，请在撰写界面发送。",
                             replyCard: .action(.init(title: "信息", detail: "收件人：\(name)", symbol: "message")))
            case .composeMail:
                let url = try mailURL(recipient: target, subject: request.subject, text: request.text)
                let app = try await open(url, bundleID: "com.apple.mail", valid: valid)
                onOpened?(app)
                return .init(text: "已将给「\(name)」的新邮件交给 Mail 撰写，请在邮件应用发送。",
                             replyCard: .action(.init(title: "邮件", detail: "收件人：\(name)", symbol: "envelope")))
            case .phoneCall:
                let url = try callURL(recipient: target, scheme: "tel")
                guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
                    throw Failure("这台 Mac 暂时没有可拨号的应用。")
                }
                return .init(text: "已准备好给「\(name)」拨号。点卡片上的按钮确认。",
                             replyCard: .action(.init(title: "拨打电话 · \(name)", detail: target,
                                                     symbol: "phone", destination: url)))
            case .faceTime:
                let url = try callURL(recipient: target, scheme: "facetime")
                let app = try await open(url, bundleID: "com.apple.FaceTime", valid: valid)
                onOpened?(app)
                return .init(text: "已将「\(name)」交给 FaceTime，请在系统提示中确认通话。",
                             replyCard: .action(.init(title: "FaceTime", detail: name, symbol: "video")))
            case .findContact:
                throw Failure("请指定要查找的联系人。")
            }
        } catch is CancellationError {
            return .init(text: "通讯操作已取消。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private enum Action: String, Sendable {
        case findContact = "find_contact"
        case composeMessage = "compose_message"
        case composeMail = "compose_mail"
        case phoneCall = "phone_call"
        case faceTime = "facetime"
    }

    private enum Field: String, Sendable {
        case name, phone, email, birthday, address
        case message

        var keys: [any CNKeyDescriptor] {
            switch self {
            case .name: []
            case .phone: [CNContactPhoneNumbersKey as CNKeyDescriptor]
            case .email: [CNContactEmailAddressesKey as CNKeyDescriptor]
            case .birthday: [CNContactBirthdayKey as CNKeyDescriptor, CNContactNonGregorianBirthdayKey as CNKeyDescriptor]
            case .address: [CNContactPostalAddressesKey as CNKeyDescriptor]
            case .message: Field.phone.keys + Field.email.keys
            }
        }
    }

    private struct Request {
        let action: Action
        let field: Field
        let lookup: Lookup?
        let recipient: String?
        let subject: String?
        let text: String?

        init(_ args: [String: Any]) throws {
            guard let value = args["action"] as? String, let action = Action(rawValue: value) else {
                throw Failure("请指定联系人查询、草稿或通话操作。")
            }
            self.action = action
            switch action {
            case .findContact:
                let raw = try Self.value("field", in: args, maximum: 16) ?? "name"
                guard let field = Field(rawValue: raw), field != .message else { throw Failure("请选择姓名、电话、邮件、生日或地址。") }
                self.field = field
            case .composeMail: field = .email
            case .phoneCall: field = .phone
            case .composeMessage, .faceTime: field = .message
            }

            let name = try Self.value("name", in: args, maximum: 200)
            let label = try Self.value("label", in: args, maximum: 60)
            recipient = try Self.value("recipient", in: args, maximum: 254)
            subject = try Self.value("subject", in: args, maximum: 998)
            text = try Self.value("text", in: args, maximum: 12_000, keepLineBreaks: true)
            if action == .findContact, name == nil { throw Failure("请指定联系人姓名或昵称。") }
            if action == .composeMessage, text == nil { throw Failure("请提供要写进信息草稿的内容。") }
            if action != .findContact, name == nil, recipient == nil { throw Failure("请提供联系人姓名或确切的收件地址。") }
            if name == nil, label != nil { throw Failure("请选择标签所属的联系人。") }
            let selectedEndpoint: String?
            if action != .findContact, let recipient {
                guard let normalized = PiriCommunication.normalized(recipient, for: action) else {
                    throw Failure("请提供有效的电子邮件地址或电话号码。")
                }
                selectedEndpoint = normalized
            } else {
                selectedEndpoint = nil
            }
            if let name {
                lookup = .init(name: name, field: field, label: label, recipient: selectedEndpoint, action: action)
            } else {
                lookup = nil
            }
        }

        private static func value(_ key: String, in args: [String: Any], maximum: Int,
                                  keepLineBreaks: Bool = false) throws -> String? {
            guard let input = args[key] else { return nil }
            guard let raw = input as? String, raw.utf8.count <= maximum,
                  raw.unicodeScalars.allSatisfy({ scalar in
                      !CharacterSet.controlCharacters.contains(scalar)
                          || (keepLineBreaks && ["\r", "\n", "\t"].contains(String(scalar)))
                  }) else {
                throw Failure("通讯参数「\(key)」无效或字数过多。")
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return keepLineBreaks ? raw : trimmed
        }
    }

    private struct Lookup: Sendable {
        let name: String
        let field: Field
        let label: String?
        let recipient: String?
        let action: Action
    }

    private struct Contact: Sendable {
        let displayName: String
        let details: [Detail]
    }

    private struct Detail: Sendable {
        let rawLabel: String?
        let value: String

        var label: String {
            rawLabel.map(CNLabeledValue<NSString>.localizedString(forLabel:)) ?? "未标记"
        }

        func matches(_ requested: String) -> Bool {
            if Self.labelKey(requested) == Self.labelKey(label) { return true }
            return rawLabel.map { Self.labelKey($0) == Self.labelKey(requested) } ?? false
        }

        private static func labelKey(_ label: String) -> String {
            switch comparable(label) {
            case comparable(CNLabelHome), "家", "家里", "家庭", "住宅": "home"
            case comparable(CNLabelWork), "公司", "工作", "单位": "work"
            case comparable(CNLabelPhoneNumberMobile), comparable(CNLabelPhoneNumberiPhone), "iphone", "手机", "移动电话": "mobile"
            default: comparable(label)
            }
        }
    }

    private struct ContactHeader: Sendable {
        let id: String
        let name: String
        let organization: String
        let exact: [String]
        let short: [String]

        nonisolated init(_ contact: CNContact) {
            id = contact.identifier
            organization = contact.organizationName
            name = CNContactFormatter.string(from: contact, style: .fullName) ?? organization
            exact = [name, contact.nickname, contact.givenName + " " + contact.familyName,
                     contact.familyName + contact.givenName, organization].map(comparable).filter { !$0.isEmpty }
            short = [contact.givenName, contact.familyName].map(comparable).filter { !$0.isEmpty }
        }

        var displayName: String {
            if name.isEmpty { return organization.isEmpty ? "无姓名联系人" : organization }
            return name
        }

        var selectionName: String {
            organization.isEmpty || organization == name ? displayName : "\(displayName)（\(organization)）"
        }
    }

    private static func find(_ lookup: Lookup, valid: () -> Bool) async throws -> Contact {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited:
            break
        case .notDetermined:
            guard Bundle.main.bundleURL.pathExtension == "app",
                  Bundle.main.object(forInfoDictionaryKey: "NSContactsUsageDescription") != nil else {
                throw Failure("请从已打包的 Plaude.app 使用通讯录。")
            }
            guard try await CNContactStore().requestAccess(for: .contacts) else { throw denied }
            try check(valid)
        case .denied, .restricted:
            throw denied
        @unknown default:
            throw denied
        }
        let task = Task.detached(priority: .userInitiated) { try read(lookup) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static var denied: Failure {
        Failure("请在「系统设置 → 隐私与安全性 → 通讯录」中允许 Plaude 查找联系人。")
    }

    private nonisolated static func read(_ lookup: Lookup) throws -> Contact {
        try Task.checkCancellation()
        let store = CNContactStore()
        let query = comparable(lookup.name)
        let nameKeys: [any CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor
        ]
        if ["self", "me", "我自己", "本人", "我的名片"].contains(query) {
            guard let me = try? store.unifiedMeContactWithKeys(toFetch: nameKeys + lookup.field.keys) else {
                throw Failure("通讯录里没有可访问的「我的名片」。")
            }
            return try resolved(ContactHeader(me), contact: me, lookup: lookup)
        }
        var requestedName = lookup.name
        if let relation = relationship(query) {
            let card = try? store.unifiedMeContactWithKeys(toFetch: [CNContactRelationsKey as CNKeyDescriptor])
            let matches = card?.contactRelations.filter { $0.label == relation }.map(\.value.name) ?? []
            let names = Set(matches)
            if names.count > 1 { throw Failure("「我的名片」中保存了多个对应关系，请说出联系人姓名。") }
            if let name = names.first { requestedName = name }
        }
        let headers = try matchingContacts(named: requestedName, store: store, nameKeys: nameKeys)
        if headers.count > 1, lookup.recipient == nil {
            throw ambiguous(headers)
        }
        var matches: [Contact] = []
        for header in headers {
            try Task.checkCancellation()
            if lookup.field == .name { return .init(displayName: header.displayName, details: []) }
            let record = try store.unifiedContact(withIdentifier: header.id, keysToFetch: lookup.field.keys)
            if lookup.recipient == nil { return try resolved(header, contact: record, lookup: lookup) }
            if let selected = try? resolved(header, contact: record, lookup: lookup), !selected.details.isEmpty {
                matches.append(selected)
            }
        }
        if matches.count > 1 { throw ambiguous(headers) }
        guard let result = matches.first else { throw Failure("提供的号码或邮件地址与该联系人的已保存信息不匹配。") }
        return result
    }

    private nonisolated static func matchingContacts(named name: String, store: CNContactStore,
                                                      nameKeys: [any CNKeyDescriptor]) throws -> [ContactHeader] {
        let query = comparable(name)
        let request = CNContactFetchRequest(keysToFetch: nameKeys)
        var exact: [ContactHeader] = []
        var short: [ContactHeader] = []
        var suggested: [ContactHeader] = []
        try store.enumerateContacts(with: request) { contact, stop in
            if Task.isCancelled { stop.pointee = true; return }
            let header = ContactHeader(contact)
            if header.exact.contains(query) { exact.append(header) }
            else if header.short.contains(query) { if short.count < 12 { short.append(header) } }
            else if suggested.count < 5, header.exact.contains(where: { $0.contains(query) }) { suggested.append(header) }
            if exact.count == 12 { stop.pointee = true }
        }
        try Task.checkCancellation()
        if !exact.isEmpty { return exact }
        if !short.isEmpty { return short }
        if !suggested.isEmpty {
            throw Failure("请使用通讯录中的姓名或昵称。可能的联系人：\(suggested.map(\.selectionName).joined(separator: "、"))。")
        }
        throw Failure("通讯录中没有匹配「\(name)」的联系人。")
    }

    private nonisolated static func ambiguous(_ headers: [ContactHeader]) -> Failure {
        let names = headers.prefix(5).map(\.selectionName).joined(separator: "、")
        return Failure("匹配到多个联系人：\(names)。请说明完整姓名或具体联系方式。")
    }

    private nonisolated static func relationship(_ query: String) -> String? {
        switch query {
        case "妈妈", "妈", "母亲", "mom", "mum", "mother": CNLabelContactRelationMother
        case "爸爸", "爸", "父亲", "dad", "father": CNLabelContactRelationFather
        case "配偶", "丈夫", "妻子", "spouse", "husband", "wife": CNLabelContactRelationSpouse
        case "伴侣", "partner": CNLabelContactRelationPartner
        default: nil
        }
    }

    private nonisolated static func resolved(_ header: ContactHeader, contact: CNContact, lookup: Lookup) throws -> Contact {
        var details: [Detail]
        switch lookup.field {
        case .name:
            details = []
        case .phone:
            details = contact.phoneNumbers.map { .init(rawLabel: $0.label, value: $0.value.stringValue) }
        case .email:
            details = contact.emailAddresses.map { .init(rawLabel: $0.label, value: $0.value as String) }
        case .message:
            details = contact.phoneNumbers.map { .init(rawLabel: $0.label, value: $0.value.stringValue) }
                + contact.emailAddresses.map { .init(rawLabel: $0.label, value: $0.value as String) }
        case .address:
            details = contact.postalAddresses.map {
                let address = CNPostalAddressFormatter.string(from: $0.value, style: .mailingAddress)
                return .init(rawLabel: $0.label, value: address.split(whereSeparator: \.isNewline).joined(separator: " "))
            }.filter { !$0.value.isEmpty }
        case .birthday:
            details = birthday(contact.birthday, label: "生日") + birthday(contact.nonGregorianBirthday, label: "非公历生日")
        }
        if let label = lookup.label {
            details = details.filter { $0.matches(label) }
            guard !details.isEmpty else { throw Failure("「\(header.displayName)」没有标为「\(label)」的对应信息。") }
        }
        if let recipient = lookup.recipient {
            details = details.filter { normalized($0.value, for: lookup.action).map(comparable) == comparable(recipient) }
        }
        return .init(displayName: header.displayName, details: details)
    }

    private nonisolated static func birthday(_ parts: DateComponents?, label: String) -> [Detail] {
        guard let parts, let month = parts.month, let day = parts.day else { return [] }
        let year = parts.year.map { "\($0) 年 " } ?? ""
        let leap = parts.isLeapMonth == true ? "闰" : ""
        return [.init(rawLabel: label, value: "\(year)\(leap)\(month) 月 \(day) 日")]
    }

    private static func endpoint(_ details: [Detail], action: Action) throws -> String {
        var targets: [String: String] = [:]
        for detail in details {
            if let target = normalized(detail.value, for: action) { targets[comparable(target)] = target }
        }
        guard !targets.isEmpty else { throw Failure("联系人没有为这项操作保存可用的联系方式。") }
        guard targets.count == 1, let target = targets.values.first else {
            let labels = Array(Set(details.map(\.label))).sorted().joined(separator: "、")
            throw Failure("这位联系人保存了多个联系方式。请选择标签（\(labels)）或指定完整的号码或地址。")
        }
        return target
    }

    private nonisolated static func comparable(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private nonisolated static func normalized(_ value: String, for action: Action) -> String? {
        switch action {
        case .composeMail: return email(value)
        case .phoneCall: return phone(value)
        case .composeMessage, .faceTime: return email(value) ?? phone(value)
        case .findContact: return nil
        }
    }

    private nonisolated static func email(_ value: String) -> String? {
        let localAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.!#$%&'*+-/=?^_`{|}~")
        let domainAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard value.utf8.count <= 254, parts.count == 2, !parts[0].isEmpty, parts[0].utf8.count <= 64,
              parts[1].contains("."), parts[0].unicodeScalars.allSatisfy(localAllowed.contains),
              parts[1].unicodeScalars.allSatisfy(domainAllowed.contains),
              !value.contains(".."), parts[0].first != ".", parts[0].last != ".",
              parts[1].split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.first != "-" && $0.last != "-"
              }) else { return nil }
        return value
    }

    private nonisolated static func phone(_ raw: String) -> String? {
        let value = raw.folding(options: .widthInsensitive, locale: .current)
            .trimmingCharacters(in: .whitespaces)
        let body = value.first == "+" ? value.dropFirst() : value[...]
        guard body.unicodeScalars.allSatisfy({ scalar in
            ("0"..."9").contains(scalar) || "()-.".unicodeScalars.contains(scalar) || CharacterSet.whitespaces.contains(scalar)
        }) else { return nil }
        let digits = body.filter { $0.isASCII && $0.isNumber }
        guard (3...20).contains(digits.count) else { return nil }
        return value.first == "+" ? "+" + digits : digits
    }

    private static func check(_ valid: () -> Bool) throws {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
    }

    private static func open(_ url: URL, bundleID: String,
                             valid: () -> Bool) async throws -> NSRunningApplication {
        try check(valid)
        let workspace = NSWorkspace.shared
        guard let aim = workspace.urlForApplication(withBundleIdentifier: bundleID),
              Bundle(url: aim)?.bundleIdentifier == bundleID else {
            throw Failure("本机找不到对应的 macOS 通讯应用。")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let running = try await workspace.open([url], withApplicationAt: aim, configuration: configuration)
        guard running.bundleIdentifier == bundleID else { throw Failure("macOS 未能打开指定的通讯应用。") }
        return running
    }

    private static func percentEncode(_ value: String, allowing extra: String = "") -> String {
        let unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        return value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: unreserved + extra)) ?? ""
    }

    private static func mailURL(recipient: String, subject: String?, text: String?) throws -> URL {
        let query = [("subject", subject), ("body", text)].compactMap { key, value in
            value.map { "\(key)=\(percentEncode($0))" }
        }.joined(separator: "&")
        guard let url = URL(string: "mailto:" + percentEncode(recipient, allowing: "@") + (query.isEmpty ? "" : "?" + query)) else {
            throw Failure("无法构造邮件草稿。")
        }
        return url
    }

    private static func callURL(recipient: String, scheme: String) throws -> URL {
        guard let url = URL(string: scheme + ":" + percentEncode(recipient, allowing: "@+")) else {
            throw Failure("无法构造通话地址。")
        }
        return url
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    /// Verifies native handoff payloads and contact matching without accessing a contact store or opening any apps.
    static func validateFixtures() throws {
        let target = "team+meeting@example.invalid"
        let subject = "提前 5 分钟？ + &"
        let text = "第一行\n第二行"
        let mail = try mailURL(recipient: target, subject: subject, text: text)
        let pieces = URLComponents(url: mail, resolvingAgainstBaseURL: false)
        guard pieces?.scheme == "mailto", pieces?.path == target,
              pieces?.queryItems == [.init(name: "subject", value: subject), .init(name: "body", value: text)],
              phone("＋８６ (138) 0013-8000") == "+8613800138000",
              phone("13800138000;ext=12") == nil, email("cc@example.invalid?body=test") == nil else {
            throw Failure("通讯工具自检失败：邮件和拨号参数的编码与校验。")
        }

        let fixture = CNMutableContact()
        fixture.givenName = "小明"
        fixture.familyName = "张"
        fixture.nickname = "老张"
        fixture.phoneNumbers = [
            CNLabeledValue(label: CNLabelHome, value: CNPhoneNumber(stringValue: "555-0100")),
            CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "555-0101"))
        ]
        let address = CNMutablePostalAddress()
        address.street = "测试路 88 号"
        address.city = "测试市"
        fixture.postalAddresses = [CNLabeledValue(label: CNLabelHome, value: address)]
        let header = ContactHeader(fixture)
        let lookup = Lookup(name: "老张", field: .phone, label: "手机", recipient: nil, action: .phoneCall)
        let contact = try resolved(header, contact: fixture, lookup: lookup)
        let home = try resolved(header, contact: fixture,
                                lookup: .init(name: "老张", field: .address, label: "家里", recipient: nil, action: .findContact))
        let allPhones = try resolved(header, contact: fixture,
                                     lookup: .init(name: "老张", field: .phone, label: nil, recipient: nil, action: .phoneCall))
        guard header.exact.contains("老张"),
              try endpoint(contact.details, action: .phoneCall) == "5550101",
              (try? endpoint(allPhones.details, action: .phoneCall)) == nil,
              home.details.count == 1, home.details[0].value.contains(address.street) else {
            throw Failure("通讯工具自检失败：昵称、标签和多个号码的消歧。")
        }
    }
}
