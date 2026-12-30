import Foundation
import libxml2

struct SearchConfig: Equatable {
    let csrf: String
    let scope: SearchScope
    let cost: Int
    let balance: Int
}

struct SearchResultItem: Identifiable, Equatable {
    let title: String
    let snippet: String
    let meta: String
    let url: URL?
    var id: String { "\(url?.absoluteString ?? "")-\(title)" }
}

struct SearchResultsPage: Equatable {
    let summary: String
    let items: [SearchResultItem]
    let next: URL?
    let currentURL: URL?
}

enum SearchSort: String, CaseIterable, Identifiable {
    case relevance
    case latest
    case created
    case replies
    case views

    var id: String { rawValue }
    var title: String {
        switch self {
        case .relevance: "综合推荐"
        case .latest: "最新回复"
        case .created: "最新发布"
        case .replies: "回复最多"
        case .views: "浏览最多"
        }
    }
}

enum SearchService {
    static func loadConfig(scope: SearchScope) async throws -> SearchConfig {
        let (data, _) = try await Community.loadHTML(Community.url(scope.path))
        return parseConfig(data, scope: scope)
    }

    static func parseConfig(_ data: Data, scope: SearchScope) -> SearchConfig {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[contains(@class,'meilisearch-search-form')]")
        var cost = 0
        var balance = 0
        NativeHTML.withXML(data) { context, _ in
            if let obj = xmlXPathEvalExpression("//form[contains(@class,'meilisearch-search-form')][1]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    cost = Int(NativeHTML.attr(node, "data-search-cost")) ?? 0
                    balance = Int(NativeHTML.attr(node, "data-search-balance")) ?? 0
                }
            }
        }
        return SearchConfig(csrf: hidden["_csrf"] ?? "", scope: scope, cost: cost, balance: balance)
    }

    static func search(config: SearchConfig, query: String, scope: SearchScope, chargeConfirmed: Bool) async throws -> SearchResultsPage {
        let encoded = NativeFormEncoding.formURLEncoded([
            ("_csrf", config.csrf),
            ("q", query.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("scope", scope.rawValue),
            ("charge_confirmed", chargeConfirmed ? "1" : "0")
        ])
        let (data, location, _) = try await Community.post(
            Community.url("/meilisearch_search"),
            contentType: encoded.contentType,
            body: encoded.body,
            referer: Community.url(scope.path)
        )
        return parseResults(data, at: location)
    }

    static func loadPage(_ url: URL) async throws -> SearchResultsPage {
        let (data, location) = try await Community.loadHTML(url)
        return parseResults(data, at: location)
    }

    static func parseResults(_ data: Data, at url: URL) -> SearchResultsPage {
        var summary = ""
        var items: [SearchResultItem] = []
        var nextURL: URL?

        NativeHTML.withXML(data) { context, text in
            summary = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' meilisearch-search-summary ')])", nil)
            let nextHref = text("//*[contains(@class,'meilisearch-search-pagination')]//a[normalize-space(.)='下一页']/@href | //div[contains(@class,'pagination')]//a[normalize-space(.)='下一页']/@href", nil)
            if !nextHref.isEmpty, let u = URL(string: nextHref, relativeTo: url)?.absoluteURL, Community.isInternal(u), u != url {
                nextURL = u
            }
            guard let obj = xmlXPathEvalExpression("//li[contains(concat(' ',normalize-space(@class),' '),' meilisearch-search-result ')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let li = set.nodeTab[i]!
                let title = text("normalize-space(.//a[contains(@class,'meilisearch-search-result-title')])", li)
                let href = text(".//a[contains(@class,'meilisearch-search-result-title')]/@href", li)
                let rawSnippet = text("normalize-space(.//*[contains(@class,'meilisearch-search-result-snippet')])", li)
                let snippet = Self.cleanSnippet(rawSnippet)
                let meta = Self.extractMeta(context: context, node: li, text: text)
                let target = href.isEmpty ? nil : URL(string: href, relativeTo: url)?.absoluteURL
                if !title.isEmpty {
                    items.append(SearchResultItem(
                        title: title,
                        snippet: snippet,
                        meta: meta,
                        url: target.flatMap { Community.isInternal($0) ? $0 : nil }
                    ))
                }
            }
        }
        return SearchResultsPage(summary: summary, items: items, next: nextURL, currentURL: url)
    }

    private static let mdHeadingRegex = try? NSRegularExpression(pattern: #"(?:^|\s)#{1,6}\s+"#)
    private static let mdImageRegex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\([^)]+\)"#)
    private static let mdLinkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#)
    private static let mdWhitespaceRegex = try? NSRegularExpression(pattern: #"\s+"#)

    static func cleanSnippet(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var s = raw
        let range = { NSRange(location: 0, length: (s as NSString).length) }
        if let r = mdImageRegex { s = r.stringByReplacingMatches(in: s, range: range(), withTemplate: "$1") }
        if let r = mdLinkRegex { s = r.stringByReplacingMatches(in: s, range: range(), withTemplate: "$1") }
        if let r = mdHeadingRegex { s = r.stringByReplacingMatches(in: s, range: range(), withTemplate: " ") }
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "> ", with: "")
        if let r = mdWhitespaceRegex { s = r.stringByReplacingMatches(in: s, range: range(), withTemplate: " ") }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractMeta(context: xmlXPathContextPtr, node: xmlNodePtr, text: (String, xmlNodePtr?) -> String) -> String {
        let metaNodes = NativeHTML.nodes(".//*[contains(@class,'meilisearch-search-result-meta')]", in: context, on: node)
        guard let metaNode = metaNodes.first else { return "" }
        let parts = NativeHTML.nodes("./*", in: context, on: metaNode)
            .map { text("normalize-space(.)", $0) }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return text("normalize-space(.)", metaNode)
    }
}

struct DirectMessageBubble: Identifiable, Equatable {
    let id: String
    let sender: String
    let time: String
    let content: String
    let isMine: Bool
    let avatar: URL?
}

struct DirectMessageThreadPage: Equatable {
    let partnerID: String
    let partnerName: String
    let csrf: String
    let actionPath: String
    let messages: [DirectMessageBubble]
}

enum DirectMessageService {
    static func loadThread(url: URL) async throws -> DirectMessageThreadPage {
        let (data, location) = try await Community.loadHTML(url)
        return parseThread(data, at: location)
    }

    static func parseThread(_ data: Data, at url: URL) -> DirectMessageThreadPage {
        var partnerName = ""
        var actionPath = url.path
        var partnerID = url.lastPathComponent
        var csrf = ""
        var messages: [DirectMessageBubble] = []

        NativeHTML.withXML(data) { context, text in
            partnerName = text("normalize-space(//*[contains(@class,'direct-messages-thread-user')]//strong)", nil)
            if partnerName.isEmpty {
                partnerName = text("normalize-space(//*[contains(@class,'direct-messages-thread-user')])", nil)
            }
            if let fObj = xmlXPathEvalExpression("//form[contains(@class,'direct-messages-compose')][1]", context) {
                defer { xmlXPathFreeObject(fObj) }
                if let set = fObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let form = set.nodeTab[0] {
                    let act = NativeHTML.attr(form, "action")
                    if !act.isEmpty { actionPath = act }
                }
            }
            let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[contains(@class,'direct-messages-compose')]")
            csrf = hidden["_csrf"] ?? ""
            if let pid = hidden["partner_id"], !pid.isEmpty { partnerID = pid }

            guard let obj = xmlXPathEvalExpression("//article[contains(concat(' ',normalize-space(@class),' '),' direct-messages-message ')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let art = set.nodeTab[i]!
                let cls = NativeHTML.attr(art, "class")
                let isMine = cls.contains("is-mine")
                let mid = NativeHTML.attr(art, "data-message-id")
                let sender = text("normalize-space(.//*[contains(@class,'direct-messages-meta')]/strong)", art)
                let time = text("normalize-space(.//*[contains(@class,'direct-messages-meta')]/time)", art)
                let content = text("normalize-space(.//*[contains(@class,'direct-messages-content')])", art)
                let src = text(".//img/@src", art)
                let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: url)?.absoluteURL
                if !content.isEmpty {
                    messages.append(DirectMessageBubble(
                        id: mid.isEmpty ? "dm-\(i)-\(time)" : mid,
                        sender: sender.isEmpty ? (isMine ? "我" : partnerName) : sender,
                        time: time,
                        content: content,
                        isMine: isMine,
                        avatar: avatar?.scheme == "https" ? avatar : nil
                    ))
                }
            }
        }
        return DirectMessageThreadPage(partnerID: partnerID, partnerName: partnerName, csrf: csrf, actionPath: actionPath, messages: messages)
    }

    static func send(thread: DirectMessageThreadPage, content: String, quoteID: String = "", imageData: Data? = nil, filename: String = "dm.jpg", mimeType: String = "image/jpeg") async throws -> DirectMessageThreadPage {
        var parts: [FormField] = [
            FormField(name: "_csrf", value: thread.csrf),
            FormField(name: "partner_id", value: thread.partnerID),
            FormField(name: "quote_id", value: quoteID),
            FormField(name: "content", value: content)
        ]
        if let imageData {
            parts.append(FormField(name: "direct_messages_image", value: "", filename: filename, mimeType: mimeType, fileData: imageData))
        }
        let encoded = NativeFormEncoding.multipart(parts)
        let target = Community.url(thread.actionPath)
        let (data, location, status) = try await Community.post(
            target,
            contentType: encoded.contentType,
            body: encoded.body,
            referer: target
        )
        guard status < 400 else {
            let feedback = NativeHTML.feedbackMessage(in: data)
            throw NSError(domain: "ShaoBingDM", code: status, userInfo: [NSLocalizedDescriptionKey: feedback.message.isEmpty ? "发送失败（HTTP \(status)）" : feedback.message])
        }
        return parseThread(data, at: location)
    }
}

enum UserProfileTab: String, CaseIterable, Identifiable {
    case topics
    case replies
    case favorites

    var id: String { rawValue }
    var title: String {
        switch self {
        case .topics: "主题"
        case .replies: "回帖"
        case .favorites: "收藏"
        }
    }
}

struct UserProfilePage: Equatable {
    let id: Int
    let name: String
    let avatar: URL?
    let group: String
    let title: String
    let serial: String
    let stats: [String: String]
    let posts: [Post]
    let replies: [AccountRecord]
    let next: URL?
}

enum UserProfileService {
    static func load(userID: Int, tab: UserProfileTab, pageURL: URL? = nil) async throws -> UserProfilePage {
        let target = pageURL ?? Community.url("/user/\(userID)?tab=\(tab.rawValue)")
        let (data, location) = try await Community.loadHTML(target)
        return parse(data, userID: userID, tab: tab, at: location)
    }

    static func parse(_ data: Data, userID: Int, tab: UserProfileTab, at url: URL) -> UserProfilePage {
        var name = "UID \(userID)"
        var avatar: URL?
        var group = ""
        var title = ""
        var serial = ""
        var stats: [String: String] = [:]
        var nextURL: URL?
        var replies: [AccountRecord] = []

        NativeHTML.withXML(data) { context, text in
            let header = "//*[contains(concat(' ',normalize-space(@class),' '),' user-header-info ')][1]"
            let parsedName = text("\(header)//a[contains(@class,'user-name')]", nil)
            if !parsedName.isEmpty { name = parsedName }
            let src = text("\(header)//img[contains(@class,'avatar-img')]/@src", nil)
            if !src.isEmpty, let u = URL(string: src, relativeTo: url)?.absoluteURL, u.scheme == "https" {
                avatar = u
            }
            group = text("\(header)//span[contains(@class,'user-uid-badge-group-name')]", nil)
            title = text("\(header)//span[contains(@class,'gacha-title-name')]", nil)
            serial = text("\(header)//span[contains(@class,'gacha-title-rarity')]", nil)
            for key in ["points", "wallet", "followers", "following", "topics", "replies"] {
                let v = text("//aside//a[@data-user-follow-stat='\(key)']/b", nil)
                if !v.isEmpty { stats[key] = v }
            }
            let nextHref = text("//div[@class='pagination']//a[normalize-space(.)='下一页']/@href", nil)
            if !nextHref.isEmpty, let u = URL(string: nextHref, relativeTo: url)?.absoluteURL, Community.isInternal(u), u != url {
                nextURL = u
            }
            if tab == .replies, let obj = xmlXPathEvalExpression("//li[contains(concat(' ',@class,' '),' post-item ')]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let row = set.nodeTab[i]!
                        let t = text(".//a[@class='post-title']", row)
                        let href = text(".//a[@class='post-title']/@href", row)
                        let excerpt = text("normalize-space(.//div[@class='profile-reply-excerpt'])", row)
                        let time = text(".//span[@data-performance-time]", row)
                        let target = href.isEmpty ? nil : URL(string: href, relativeTo: url)?.absoluteURL
                        if !t.isEmpty {
                            replies.append(AccountRecord(title: t, subtitle: excerpt, value: time, url: target.flatMap { Community.isInternal($0) ? $0 : nil }, avatar: nil))
                        }
                    }
                }
            }
        }

        let posts = tab == .replies ? [] : ((try? Community.parse(data, at: url).posts) ?? [])
        return UserProfilePage(id: userID, name: name, avatar: avatar, group: group, title: title, serial: serial, stats: stats, posts: posts, replies: replies, next: nextURL)
    }
}
