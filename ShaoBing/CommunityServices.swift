import Foundation
import libxml2

struct ActivitySignal: Identifiable, Equatable {
    let label: String
    let value: String
    let scoreText: String
    let current: Double
    let max: Double
    var id: String { label }
    var progress: Double { max > 0 ? min(1, Swift.max(0, current / max)) : 0 }
}

struct CommunityActivityPage: Equatable {
    let score: String
    let tier: String
    let statusNote: String
    let signals: [ActivitySignal]
}

struct DirectMessageThread: Identifiable, Equatable {
    let name: String
    let time: String
    let preview: String
    let avatar: URL?
    let url: URL?
    var id: String { "\(name)-\(time)-\(url?.absoluteString ?? "")" }
}

struct WalletPage: Equatable {
    let balance: String
    let notice: String
    let items: [String]
}

enum WalletTab: String, CaseIterable, Identifiable {
    case recharge
    case transactions
    case codes

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recharge: "烧饼充值"
        case .transactions: "收支明细"
        case .codes: "兑换订单"
        }
    }
    var path: String { self == .recharge ? "/community_wallet" : "/community_wallet?tab=\(rawValue)" }
}

struct InviteStat: Identifiable, Equatable {
    let value: String
    let label: String
    var id: String { label }
}

struct InvitedUserItem: Identifiable, Equatable {
    let name: String
    let state: String
    let reward: String
    let detail: String
    let avatar: URL?
    let url: URL?
    var id: String { "\(name)-\(url?.absoluteString ?? "")" }
}

struct InviteRecordsPage: Equatable {
    let summary: String
    let stats: [InviteStat]
    let users: [InvitedUserItem]
}

enum PromotionTab: String, CaseIterable, Identifiable {
    case all = ""
    case orders = "orders"
    case reservations = "reservations"

    var id: String { rawValue.isEmpty ? "all" : rawValue }
    var title: String {
        switch self {
        case .all: "全部广告位"
        case .orders: "我的广告位"
        case .reservations: "我的预定"
        }
    }
    var path: String { rawValue.isEmpty ? "/promotions" : "/promotions?tab=\(rawValue)" }
}

struct PromotionSlot: Identifiable, Equatable {
    let title: String
    let adText: String
    let meta: String
    let isImage: Bool
    let targetURL: URL?
    var id: String { "\(title)-\(meta)" }
}

struct PromotionsPage: Equatable {
    let summary: String
    let slots: [PromotionSlot]
    let emptyText: String
}

struct SelfPinPage: Equatable {
    let countText: String
    let items: [String]
    let emptyText: String
}

enum OrderSide: String, CaseIterable, Identifiable {
    case buy
    case sell

    var id: String { rawValue }
    var title: String { self == .buy ? "我的购买" : "我的出售" }

    static func path(side: OrderSide, type: OrderTypeFilter) -> String {
        "/my_orders?side=\(side.rawValue)&type=\(type.rawValue)"
    }
}

enum OrderTypeFilter: String, CaseIterable, Identifiable {
    case all
    case paid
    case card

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .paid: "付费可见"
        case .card: "发卡帖"
        }
    }
}

struct OrderItem: Identifiable, Equatable {
    let title: String
    let price: String
    let topicTitle: String
    let topicURL: URL?
    let meta: String
    let settlement: String
    let secretCode: String
    let refundLabel: String
    var orderID: String = ""
    var orderKind: String = ""
    var refundCSRF: String = ""
    var refundActionPath: String = ""
    var id: String { orderID.isEmpty ? "\(title)-\(meta)-\(price)" : "\(orderKind)-\(orderID)" }
}

struct OrdersPage: Equatable {
    let items: [OrderItem]
    let emptyText: String
    let next: URL?
}

enum SearchScope: String, CaseIterable, Identifiable {
    case title
    case all
    case body
    case reply
    case user
    case node

    var id: String { rawValue }
    var title: String {
        switch self {
        case .title: "标题"
        case .all: "全部内容"
        case .body: "主题正文"
        case .reply: "回帖"
        case .user: "用户"
        case .node: "节点"
        }
    }
    var path: String {
        self == .title ? "/search" : "/search?scope=\(rawValue)"
    }
}

enum CommunityServices {
    private static func withXML(_ data: Data, _ body: (xmlXPathContextPtr, (String, xmlNodePtr?) -> String) -> Void) {
        NativeHTML.withXML(data, body)
    }

    private static func nodeAttr(_ node: xmlNodePtr, _ key: String) -> String {
        NativeHTML.attr(node, key)
    }

    static func loadActivity(userID: Int) async throws -> CommunityActivityPage {
        let (data, _) = try await Community.loadHTML(Community.url("/community_activity/\(userID)"))
        return parseActivity(data)
    }

    static func parseActivity(_ data: Data) -> CommunityActivityPage {
        var score = ""
        var tier = ""
        var statusNote = ""
        var signals: [ActivitySignal] = []
        withXML(data) { context, text in
            score = text("//div[contains(@class,'community-activity-score-head')]//strong", nil)
            tier = text("//div[contains(@class,'community-activity-tier')]", nil)
            statusNote = text("normalize-space(//p[contains(@class,'community-activity-status')] | //div[contains(@class,'community-activity-status')])", nil)
            guard let obj = xmlXPathEvalExpression("//div[contains(concat(' ',normalize-space(@class),' '),' community-activity-signal-card ')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let card = set.nodeTab[i]!
                let label = text(".//div[contains(@class,'community-activity-signal-head')]/div/span", card)
                let value = text(".//div[contains(@class,'community-activity-signal-head')]/div/strong", card)
                let scoreText = text(".//b[contains(@class,'community-activity-signal-score')]", card)
                var cur = 0.0
                var maxV = 0.0
                let prev = context.pointee.node
                context.pointee.node = card
                if let pObj = xmlXPathEvalExpression(".//div[contains(@class,'community-activity-progress')][1]", context) {
                    if let pSet = pObj.pointee.nodesetval?.pointee, pSet.nodeNr > 0, let bar = pSet.nodeTab[0] {
                        cur = Double(nodeAttr(bar, "aria-valuenow")) ?? 0
                        maxV = Double(nodeAttr(bar, "aria-valuemax")) ?? 0
                    }
                    xmlXPathFreeObject(pObj)
                }
                context.pointee.node = prev
                if !label.isEmpty {
                    signals.append(ActivitySignal(label: label, value: value, scoreText: scoreText, current: cur, max: maxV))
                }
            }
        }
        return CommunityActivityPage(score: score, tier: tier, statusNote: statusNote, signals: signals)
    }

    static func loadDirectMessages() async throws -> [DirectMessageThread] {
        let (data, location) = try await Community.loadHTML(Community.url("/direct_messages"))
        return parseDirectMessages(data, at: location)
    }

    static func parseDirectMessages(_ data: Data, at url: URL) -> [DirectMessageThread] {
        var threads: [DirectMessageThread] = []
        withXML(data) { context, text in
            guard let obj = xmlXPathEvalExpression("//a[contains(concat(' ',normalize-space(@class),' '),' direct-messages-conversation ')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let a = set.nodeTab[i]!
                let name = text(".//strong", a)
                let time = text(".//time", a)
                let preview = text(".//small", a)
                let href = text("./@href", a)
                let src = text(".//img/@src", a)
                let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: url)?.absoluteURL
                let target = href.isEmpty ? nil : URL(string: href, relativeTo: url)?.absoluteURL
                if !name.isEmpty {
                    threads.append(DirectMessageThread(
                        name: name, time: time, preview: preview,
                        avatar: avatar?.scheme == "https" ? avatar : nil,
                        url: target.flatMap { Community.isInternal($0) ? $0 : nil }
                    ))
                }
            }
        }
        return threads
    }

    static func loadWallet(_ tab: WalletTab) async throws -> WalletPage {
        let (data, _) = try await Community.loadHTML(Community.url(tab.path))
        return parseWallet(data)
    }

    static func parseWallet(_ data: Data) -> WalletPage {
        var balance = "0"
        var notice = ""
        var items: [String] = []
        withXML(data) { context, text in
            let rawBal = text("//div[contains(@class,'community-wallet-balance')]/strong", nil).filter { $0.isNumber || $0 == "." || $0 == "," }
            if !rawBal.isEmpty { balance = rawBal }
            notice = text("normalize-space(//section[contains(@class,'community-wallet-hero')]//p)", nil)
            if let obj = xmlXPathEvalExpression("//*[contains(concat(' ',normalize-space(@class),' '),' community-wallet-card ')]//li[not(contains(@class,'empty-state'))]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let txt = text("normalize-space(.)", set.nodeTab[i])
                        if !txt.isEmpty { items.append(txt) }
                    }
                }
            }
        }
        return WalletPage(balance: balance, notice: notice, items: items)
    }

    static func loadInviteRecords() async throws -> InviteRecordsPage {
        let (data, location) = try await Community.loadHTML(Community.url("/invite_center?view=records"))
        return parseInviteRecords(data, at: location)
    }

    static func parseInviteRecords(_ data: Data, at url: URL) -> InviteRecordsPage {
        var summary = ""
        var stats: [InviteStat] = []
        var users: [InvitedUserItem] = []
        withXML(data) { context, text in
            summary = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' invite-center-list-summary ')])", nil)
            if let sObj = xmlXPathEvalExpression("//*[contains(concat(' ',normalize-space(@class),' '),' invite-center-stats ')]/*", context) {
                defer { xmlXPathFreeObject(sObj) }
                if let set = sObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let node = set.nodeTab[i]!
                        let v = text(".//strong | .//b", node)
                        let full = text("normalize-space(.)", node)
                        let label = full.replacingOccurrences(of: v, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !full.isEmpty {
                            stats.append(InviteStat(value: v.isEmpty ? full : v, label: label))
                        }
                    }
                }
            }
            if let uObj = xmlXPathEvalExpression("//li[contains(concat(' ',normalize-space(@class),' '),' invite-center-user ')]", context) {
                defer { xmlXPathFreeObject(uObj) }
                if let set = uObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let li = set.nodeTab[i]!
                        let name = text(".//strong/a", li)
                        let state = text(".//em[contains(@class,'invite-center-state')]", li)
                        let reward = text(".//b[contains(@class,'invite-center-reward-paid')]", li)
                        let detail = text("normalize-space(.//div[contains(@class,'admin-user-text')]/span[1])", li)
                        let href = text(".//strong/a/@href", li)
                        let src = text(".//img/@src", li)
                        let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: url)?.absoluteURL
                        let target = href.isEmpty ? nil : URL(string: href, relativeTo: url)?.absoluteURL
                        if !name.isEmpty {
                            users.append(InvitedUserItem(
                                name: name, state: state, reward: reward, detail: detail,
                                avatar: avatar?.scheme == "https" ? avatar : nil,
                                url: target.flatMap { Community.isInternal($0) ? $0 : nil }
                            ))
                        }
                    }
                }
            }
        }
        return InviteRecordsPage(summary: summary, stats: stats, users: users)
    }

    static func loadPromotions(_ tab: PromotionTab) async throws -> PromotionsPage {
        let (data, location) = try await Community.loadHTML(Community.url(tab.path))
        return parsePromotions(data, at: location)
    }

    static func parsePromotions(_ data: Data, at url: URL) -> PromotionsPage {
        var summary = ""
        var slots: [PromotionSlot] = []
        var emptyText = ""
        withXML(data) { context, text in
            summary = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' sidebar-promotions-hero ')]//p)", nil)
            emptyText = text("normalize-space(//li[contains(@class,'empty-state')])", nil)
            guard let obj = xmlXPathEvalExpression("//li[contains(@class,'sidebar-promotions-placement-')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let li = set.nodeTab[i]!
                let isImage = nodeAttr(li, "class").contains("placement-image")
                let title = text(".//div[contains(@class,'sidebar-promotions-placement-content')]/strong", li)
                let meta = text(".//div[contains(@class,'sidebar-promotions-placement-content')]/span", li)
                let adText = text("normalize-space(.//a[contains(@class,'sidebar-promotions-slot')])", li)
                let href = text(".//a[contains(@class,'sidebar-promotions-slot')]/@href", li)
                let target = Community.unwrapRedirect(href, relativeTo: url)
                if !title.isEmpty {
                    slots.append(PromotionSlot(title: title, adText: adText, meta: meta, isImage: isImage, targetURL: target))
                }
            }
        }
        return PromotionsPage(summary: summary, slots: slots, emptyText: emptyText)
    }

    static func loadSelfPinRecords() async throws -> SelfPinPage {
        let (data, _) = try await Community.loadHTML(Community.url("/self_pin_records"))
        return parseSelfPinRecords(data)
    }

    static func parseSelfPinRecords(_ data: Data) -> SelfPinPage {
        var countText = ""
        var items: [String] = []
        var emptyText = ""
        withXML(data) { context, text in
            countText = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' self-pin-orders-head ')]//span)", nil)
            if countText.isEmpty {
                countText = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' self-pin-orders-hero ')]//p)", nil)
            }
            emptyText = text("normalize-space(//li[contains(@class,'self-pin-empty')])", nil)
            if let obj = xmlXPathEvalExpression("//ul[contains(@class,'self-pin-order-list')]/li[not(contains(@class,'self-pin-empty'))]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let txt = text("normalize-space(.)", set.nodeTab[i])
                        if !txt.isEmpty { items.append(txt) }
                    }
                }
            }
        }
        return SelfPinPage(countText: countText, items: items, emptyText: emptyText)
    }

    static func loadOrders(side: OrderSide, type: OrderTypeFilter, pageURL: URL? = nil) async throws -> OrdersPage {
        let target = pageURL ?? Community.url(OrderSide.path(side: side, type: type))
        let (data, location) = try await Community.loadHTML(target)
        return parseOrders(data, at: location)
    }

    static func parseOrders(_ data: Data, at url: URL) -> OrdersPage {
        var items: [OrderItem] = []
        var emptyText = ""
        var nextURL: URL?
        withXML(data) { context, text in
            emptyText = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' my-orders ')]//*[contains(@class,'empty-state')])", nil)
            let nextHref = text("//div[contains(@class,'pagination')]//a[normalize-space(.)='下一页']/@href", nil)
            if !nextHref.isEmpty, let u = URL(string: nextHref, relativeTo: url)?.absoluteURL, Community.isInternal(u), u != url {
                nextURL = u
            }
            guard let obj = xmlXPathEvalExpression("//*[contains(concat(' ',normalize-space(@class),' '),' my-orders ')]//article", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let art = set.nodeTab[i]!
                let title = text("normalize-space(.//header/strong)", art)
                let price = text("normalize-space(.//header/b)", art)
                let topicTitle = text("normalize-space(.//div[1]/a)", art)
                let topicHref = text(".//div[1]/a/@href", art)
                let topicURL = topicHref.isEmpty ? nil : URL(string: topicHref, relativeTo: url)?.absoluteURL
                let meta = text("normalize-space(.//small[1])", art)
                let settlement = text("normalize-space(.//small[2])", art)
                let secretCode = text("normalize-space(.//details//code)", art)
                let refundLabel = text("normalize-space(.//details//form//button)", art)
                var orderID = ""
                var orderKind = ""
                var refundCSRF = ""
                var refundAction = ""
                let prev = context.pointee.node
                context.pointee.node = art
                if let fObj = xmlXPathEvalExpression(".//details//form[1]", context) {
                    defer { xmlXPathFreeObject(fObj) }
                    if let fSet = fObj.pointee.nodesetval?.pointee, fSet.nodeNr > 0, let form = fSet.nodeTab[0] {
                        refundAction = nodeAttr(form, "action")
                    }
                }
                if let iObj = xmlXPathEvalExpression(".//details//form//input[@type='hidden' and @name]", context) {
                    defer { xmlXPathFreeObject(iObj) }
                    if let iSet = iObj.pointee.nodesetval?.pointee {
                        for j in 0..<Int(iSet.nodeNr) {
                            let inp = iSet.nodeTab[j]!
                            let k = nodeAttr(inp, "name")
                            let v = nodeAttr(inp, "value")
                            if k == "_csrf" { refundCSRF = v }
                            if k == "order_id" { orderID = v }
                            if k == "kind" { orderKind = v }
                        }
                    }
                }
                context.pointee.node = prev
                if !title.isEmpty || !topicTitle.isEmpty {
                    items.append(OrderItem(
                        title: title.isEmpty ? topicTitle : title,
                        price: price,
                        topicTitle: topicTitle,
                        topicURL: topicURL.flatMap { Community.isInternal($0) ? $0 : nil },
                        meta: meta,
                        settlement: settlement,
                        secretCode: secretCode,
                        refundLabel: refundLabel,
                        orderID: orderID,
                        orderKind: orderKind,
                        refundCSRF: refundCSRF,
                        refundActionPath: refundAction
                    ))
                }
            }
        }
        return OrdersPage(items: items, emptyText: emptyText, next: nextURL)
    }
}
