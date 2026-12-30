import Foundation
import CryptoKit

extension AccountRecord {
    var notificationID: String {
        let parts = [url?.absoluteString ?? "", secondaryURL?.absoluteString ?? "", title, badge, subtitle, value]
        return Data(SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))).base64EncodedString()
    }
}

struct NotificationInboxCache {
    struct Entry: Identifiable {
        let id: String
        let record: AccountRecord
        let category: NotificationCategory
        let target: NotificationTarget?
    }

    private var seen: Set<String> = []
    private var groups: [NotificationCategory: [Entry]] = [:]
    private(set) var userID: Int?
    private(set) var next: URL?

    func entries(for category: NotificationCategory) -> [Entry] { groups[category] ?? [] }

    mutating func append(_ records: [AccountRecord], next: URL?, userID: Int) {
        if self.userID != userID {
            self = NotificationInboxCache()
            self.userID = userID
        }
        for record in records {
            let id = record.notificationID
            guard seen.insert(id).inserted else { continue }
            let category = NotificationCategory.classify(record)
            let entry = Entry(id: id, record: record, category: category,
                              target: NotificationTarget(record: record, userID: userID, category: category))
            groups[.all, default: []].append(entry)
            groups[category, default: []].append(entry)
        }
        self.next = next.flatMap { AccountListKind.notifications.matches($0, userID: userID) ? $0 : nil }
    }
}

enum NotificationTarget: Hashable, Codable {
    case direct(Int)
    case topic(id: Int, floor: Int?)
    case reply(topic: Int, id: Int, page: Int)
    case points
    case titles(Int)

    private var valid: Bool {
        switch self {
        case .direct(let id): id > 0
        case .topic(let id, let floor): id > 0 && (1...Int(Int32.max)).contains(floor ?? 1)
        case .reply(let topic, let id, let page): topic > 0 && id > 0 && (1...Int(Int32.max)).contains(page)
        case .points: true
        case .titles(let tab): (0...2).contains(tab)
        }
    }

    func userInfo(userID: Int) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = ["userID": userID]
        if valid { info["target"] = try? JSONEncoder().encode(self) }
        return info
    }

    init?(userInfo: [AnyHashable: Any], userID: Int) {
        guard userID > 0, userInfo["userID"] as? Int == userID,
              let data = userInfo["target"] as? Data,
              let target = try? JSONDecoder().decode(Self.self, from: data), target.valid,
              target != .direct(userID) else { return nil }
        self = target
    }

    init?(record: AccountRecord, userID: Int, category: NotificationCategory? = nil) {
        guard userID > 0 else { return nil }
        let kind = category ?? NotificationCategory.classify(record)
        if let url = record.url {
            guard Community.isInternal(url), url.user == nil, url.password == nil,
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
            let path = parts.path
            if path.hasPrefix("/direct_messages/") {
                guard let id = Int(path.dropFirst(17)), path == "/direct_messages/\(id)", id > 0, id != userID else { return nil }
                self = .direct(id)
                return
            }
            if path.hasPrefix("/topic/") {
                guard kind != .direct, let id = Int(path.dropFirst(7)), path == "/topic/\(id)", id > 0 else { return nil }
                guard let target = Self.topicTarget(id: id, parts: parts, body: record.subtitle), target.valid else { return nil }
                self = target
                return
            }
            if AccountListKind.points.matches(url, userID: userID) {
                self = .points
                return
            }
            switch path {
            case "/gacha_profile": self = .titles(0); return
            case "/gacha_market", "/gacha_market_orders", "/gacha_market_mine": self = .titles(1); return
            case "/gacha": self = .titles(2); return
            default:
                guard path.hasPrefix("/user/"), let actor = Int(path.dropFirst(6)), actor > 0,
                      parts.query == nil else { return nil }
            }
        }
        switch kind {
        case .title: self = .titles(0)
        case .reward where [record.badge, record.subtitle].contains(where: { $0.contains("积分") || $0.contains("打赏") }): self = .points
        default: return nil
        }
    }

    private static func topicTarget(id: Int, parts: URLComponents, body: String) -> Self? {
        var floor: Int?
        var reply: Int?
        var page: Int?
        for item in parts.queryItems ?? [] {
            let number = item.value.flatMap(Int.init)
            switch item.name {
            case "floor", "reply_floor":
                guard floor == nil, let number, number > 0 else { return nil }
                floor = number
            case "replyid", "reply_id":
                guard reply == nil, let number, number > 0 else { return nil }
                reply = number
            case "p":
                guard page == nil, let number, number > 0 else { return nil }
                page = number
            default: continue
            }
        }
        func match(_ text: String, pattern: String) -> Int? {
            guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
            return Int(text[range].filter(\.isNumber))
        }
        let anchor = parts.fragment?.lowercased() ?? ""
        if let value = match(anchor, pattern: #"^(?:floor[-_]?)?\d+$"#) {
            guard floor == nil || floor == value else { return nil }
            floor = value
        } else if let value = match(anchor, pattern: #"^(?:reply(?:id)?|post)[-_]?\d+$"#) {
            guard value > 0, reply == nil || reply == value else { return nil }
            reply = value
        } else if anchor.hasPrefix("reply") || anchor.hasPrefix("floor") || anchor.hasPrefix("post-") || anchor.hasPrefix("post_") {
            return nil
        }
        if let floor { return .topic(id: id, floor: floor) }
        if let reply { return .reply(topic: id, id: reply, page: page ?? 1) }
        return .topic(id: id, floor: match(body, pattern: #"第\s*\d+\s*楼|#\s*\d+(?!\d)|\d+\s*楼"#))
    }

    static func replyFloor(in data: Data, replyID: Int) -> Int? {
        guard replyID > 0 else { return nil }
        var floor: Int?
        let matchers = [
            "@id='replyid\(replyID)'", "@id='replyid-\(replyID)'", "@id='replyid_\(replyID)'",
            "@id='reply-\(replyID)'", "@id='reply_\(replyID)'", "@id='reply\(replyID)'",
            "@id='post-\(replyID)'", "@id='post_\(replyID)'", "@id='post\(replyID)'",
            "@data-reply-id='\(replyID)'", "@data-post-id='\(replyID)'"
        ].joined(separator: " or ")
        NativeHTML.withXML(data) { _, text in
            let row = "//ul[contains(@class,'topic-post-list')]/li[\(matchers)]"
            let number = Int(text("\(row)/@data-floor", nil)) ?? Int(text("\(row)//a[contains(@class,'post-floor')]", nil).filter(\.isNumber))
            if let number, number > 0, number <= Int32.max { floor = number }
        }
        return floor
    }
}
