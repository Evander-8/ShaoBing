import Foundation
import libxml2

extension NativeHTML {
    static func nodes(_ xpath: String, in context: xmlXPathContextPtr, on node: xmlNodePtr? = nil) -> [xmlNodePtr] {
        let previous = context.pointee.node
        if let node { context.pointee.node = node }
        defer { context.pointee.node = previous }
        guard let result = xmlXPathEvalExpression(xpath, context) else { return [] }
        defer { xmlXPathFreeObject(result) }
        guard let set = result.pointee.nodesetval?.pointee, set.nodeNr > 0 else { return [] }
        return (0..<Int(set.nodeNr)).compactMap { set.nodeTab[$0] }
    }
}

struct GachaFailure: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

enum GachaHTTP {
    static let uncertain = "暂时无法确认操作结果，请刷新核对后再试。"

    static func load(_ url: URL) async throws -> Data {
        guard Community.isInternal(url), url.path.hasPrefix("/gacha") else { throw URLError(.unsupportedURL) }
        let (data, location) = try await Community.loadHTML(url)
        guard location.path == url.path else { throw GachaFailure("请检查社区登录状态后重试。") }
        return data
    }

    static func submit(_ action: String, fields: [(String, String)], referer: URL) async throws -> String {
        let allowed = ["/gacha_equip", "/gacha_unequip", "/gacha_title_lock", "/gacha_market_buy", "/gacha_market_publish",
                       "/gacha_market_cancel", "/gacha_forge", "/gacha_recycle", "/gacha_recipe_craft"]
        guard allowed.contains(action), Community.isInternal(referer),
              fields.contains(where: { $0.0 == "_csrf" && !$0.1.isEmpty }) else { throw GachaFailure("操作信息已失效，请刷新后再试。") }
        let body = NativeFormEncoding.multipart(fields.map { FormField(name: $0.0, value: $0.1) })
        let response = try await Community.post(Community.url(action), contentType: body.contentType, body: body.body, referer: referer, ajax: true)
        let message = try result(response.data, status: response.statusCode)
        await FeedCache.shared.clear()
        return message
    }

    static func result(_ data: Data, status: Int) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let notice = NativeHTML.feedbackMessage(in: data)
            throw GachaFailure(notice.isError ? notice.message : uncertain)
        }
        guard let ok = NativeHTML.parseOKFlag(json["ok"]) else { throw GachaFailure(uncertain) }
        let parts = [json["message"], json["tip"], json["error"]]
            .compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard (200..<300).contains(status), ok else { throw GachaFailure(parts.first ?? "操作失败，请刷新后重试。") }
        if parts.isEmpty { return "操作完成" }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return unique.joined(separator: "，")
    }

    static func flash(_ data: Data) -> String {
        NativeHTML.flashMessage(in: data)
    }
}

struct GachaGiftTitle: Identifiable, Decodable {
    let id: Int
    let name: String
    let rarity: String
    let instances: [Instance]
    struct Instance: Identifiable, Decodable {
        let id: Int
        let serial: String
    }
}

struct GachaTitle: Identifiable {
    let name: String
    let icon: String
    let rarity: String
    let detail: String
    let meta: String
    let equipped: Bool
    let instance: String
    let options: [SelectOption]
    let gift: GachaGiftTitle?
    let equip: [String: String]
    let unequip: [String: String]
    let lock: [String: String]
    var id: String { lock["inventory_id"] ?? name }
    var locked: Bool { lock["locked"] == "0" }
    var serial: String { options.first { $0.value == instance }?.label ?? "" }
}

struct GachaCollection {
    var titles: [GachaTitle] = []
    var userID: Int?
    var protectedUR = false
    var current: GachaTitle? { titles.first { $0.equipped } }

    static func load(userID: Int) async throws -> Self {
        let data = try await GachaHTTP.load(Community.url("/gacha_profile"))
        let page = try parse(data)
        guard userID == page.userID else { throw GachaFailure("登录状态有变，请返回「我的」刷新。") }
        return page
    }

    static func parse(_ data: Data) throws -> Self {
        var page = Self()
        var incomplete = false
        NativeHTML.withXML(data) { context, text in
            let path = text("//aside//*[contains(@class,'user-header-info')]//a[contains(@class,'user-name')]/@href", nil)
            guard path.hasPrefix("/user/"), !NativeHTML.nodes("//*[contains(@class,'gacha-profile-page')]", in: context).isEmpty else { return }
            page.userID = Int(path.dropFirst(6))
            let equippedID = text("//*[@data-jubaopen-rights-guard]/@data-equipped-instance", nil)
            page.protectedUR = (Int(text("//*[@data-jubaopen-rights-guard]/@data-equipped-title", nil)) ?? 0) > 0
            let items = NativeHTML.nodes("//div[contains(concat(' ',normalize-space(@class),' '),' gacha-profile-item ')]", in: context)
            let hasContainer = !NativeHTML.nodes("//*[contains(@class,'gacha-profile-grid') or (contains(@class,'gacha-profile-page') and .//*[contains(@class,'empty')])]", in: context).isEmpty
            for item in items {
                func fields(_ action: String) -> [String: String] {
                    var values: [String: String] = [:]
                    for input in NativeHTML.nodes(".//form[@action='/gacha_\(action)']//input[@name and @type='hidden']", in: context, on: item) {
                        values[NativeHTML.attr(input, "name")] = NativeHTML.attr(input, "value")
                    }
                    return values
                }
                let name = text(".//span[@class='gacha-title-name']", item)
                guard !name.isEmpty else { continue }
                let rank = text(".//span[@class='gacha-title-rarity']", item)
                let equipped = NativeHTML.attr(item, "class").contains("is-equipped")
                let options = NativeHTML.nodes(".//select[@name='instance_id']/option[not(@disabled)]", in: context, on: item).compactMap { node -> SelectOption? in
                    let id = NativeHTML.attr(node, "value")
                    return (Int(id) ?? 0) > 0 ? SelectOption(value: id, label: text("normalize-space(.)", node)) : nil
                }
                let selected = text(".//select[@name='instance_id']/option[@selected]/@value", item)
                let instance = options.first { $0.label == "#" + rank }?.value ?? (selected.isEmpty ? equippedID : selected)
                let giftData = text(".//button[contains(@class,'gacha-gift-btn') and not(@disabled)]/@onclick", item)
                var gift: GachaGiftTitle?
                if let a = giftData.firstIndex(of: "{"), let b = giftData.lastIndex(of: "}"), a < b {
                    gift = try? NativeHTML.decodeJSON(GachaGiftTitle.self, from: Data(giftData[a...b].utf8))
                }
                page.titles.append(GachaTitle(name: name, icon: text(".//span[@class='gacha-title-icon']", item),
                    rarity: options.isEmpty ? rank : "UR", detail: text(".//*[contains(@class,'gacha-profile-desc')]", item),
                    meta: text("normalize-space(.//*[contains(@class,'gacha-profile-meta')])", item), equipped: equipped,
                    instance: equipped && !options.isEmpty ? instance : "", options: options, gift: gift,
                    equip: fields("equip"), unequip: fields("unequip"), lock: fields("title_lock")))
            }
            if (!items.isEmpty && page.titles.isEmpty) ||
                (items.isEmpty && !hasContainer) ||
                (page.protectedUR && page.current == nil) {
                incomplete = true
            }
        }
        guard page.userID != nil else { throw GachaFailure("无法读取称号，请检查登录状态。") }
        guard !incomplete else { throw GachaFailure("称号列表解析不完整，请稍后刷新重试。") }
        return page
    }
}

enum GachaChange {
    case equip(GachaTitle, String), unequip(GachaTitle), lock(GachaTitle)

    var item: GachaTitle {
        switch self { case let .equip(t, _), let .unequip(t), let .lock(t): t }
    }
    var action: String {
        switch self { case .equip: "/gacha_equip"; case .unequip: "/gacha_unequip"; case .lock: "/gacha_title_lock" }
    }
    var label: String {
        switch self {
        case let .equip(t, id): return "佩戴「\(t.name)」" + (t.options.first { $0.value == id }?.label ?? "")
        case .unequip: return "卸下「\(item.name)」"
        case .lock: return (item.locked ? "解锁" : "锁定") + "「\(item.name)」"
        }
    }

    func needsConfirmation(_ page: GachaCollection) -> Bool {
        if case .lock = self { return false }
        return page.protectedUR || page.current?.rarity == "UR"
    }

    func fields(confirmed: Bool) throws -> [(String, String)] {
        var values: [String: String]
        switch self {
        case let .equip(title, instance):
            values = title.equip
            guard let id = values["title_id"], (Int(id) ?? 0) > 0 else { throw GachaFailure("称号资料有变，请刷新。") }
            if title.rarity == "UR" {
                guard title.options.contains(where: { $0.value == instance }) else { throw GachaFailure("请选择有效的 UR 编号。") }
                values["instance_id"] = instance
            }
        case .unequip: values = item.unequip
        case .lock: values = item.lock
        }
        if confirmed { values["jubaopen_confirm"] = "1" }
        return values.map { ($0.key, $0.value) }
    }

    func verified(in page: GachaCollection) -> Bool {
        guard let updated = page.titles.first(where: { $0.id == item.id }) else { return false }
        switch self {
        case let .equip(_, instance): return updated.equipped && updated.instance == instance
        case .unequip: return page.current == nil && updated.unequip.isEmpty && !updated.equip.isEmpty
        case .lock: return updated.lock["locked"] == (item.locked ? "1" : "0")
        }
    }
}
