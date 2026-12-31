import Foundation
import WebKit
import libxml2

struct Post: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
    let author: String
    let avatar: URL?
    let forum: String
    let forumID: Int?
    let activity: String
    let replies: String
    let views: String
    let badge: String
    let statusTags: [String]
    let pageCount: Int

    var url: URL { Community.url("/topic/\(id)") }
    var isPinned: Bool { badge == "置顶" }
    var isPromotion: Bool { badge == "推广" }

    var replyCount: Int { Int(replies.filter(\.isNumber)) ?? 0 }
    var viewCount: Int { Int(views.filter(\.isNumber)) ?? 0 }

    init(
        id: Int,
        title: String,
        author: String,
        avatar: URL? = nil,
        forum: String,
        forumID: Int? = nil,
        activity: String = "",
        replies: String = "0",
        views: String = "0",
        badge: String = "",
        statusTags: [String] = [],
        pageCount: Int = 1
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.avatar = avatar
        self.forum = forum
        self.forumID = forumID
        self.activity = activity
        self.replies = replies
        self.views = views
        self.badge = badge
        self.statusTags = statusTags
        self.pageCount = max(1, pageCount)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        author = try c.decode(String.self, forKey: .author)
        avatar = try c.decodeIfPresent(URL.self, forKey: .avatar)
        forum = try c.decode(String.self, forKey: .forum)
        forumID = try c.decodeIfPresent(Int.self, forKey: .forumID)
        activity = try c.decodeIfPresent(String.self, forKey: .activity) ?? ""
        replies = try c.decodeIfPresent(String.self, forKey: .replies) ?? "0"
        views = try c.decodeIfPresent(String.self, forKey: .views) ?? "0"
        badge = try c.decodeIfPresent(String.self, forKey: .badge) ?? ""
        statusTags = try c.decodeIfPresent([String].self, forKey: .statusTags) ?? []
        pageCount = max(1, try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1)
    }
}

struct NodeTag: Identifiable, Hashable, Codable {
    let id: Int
    let name: String
    let count: String
    var desc: String = ""
    var author: String = ""
    var updated: String = ""
    var tag: String = ""
    var avatar: URL? = nil
}

struct HotTopic: Identifiable, Hashable {
    let id: Int
    let title: String
    let countText: String
    var url: URL { Community.url("/topic/\(id)") }
}

enum HotPeriod: String, CaseIterable, Identifiable {
    case day = "24h"
    case dayAndHalf = "36h"
    case week = "week"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "24小时"
        case .dayAndHalf: "36小时"
        case .week: "一周"
        }
    }
}

enum ContentBlock: Identifiable, Hashable {
    case heading(Int, String)
    case paragraph(AttributedString)
    case quote(AttributedString)
    case code(String)
    case image(URL, String)

    var id: String {
        switch self {
        case .heading(let level, let text): "h\(level)-\(text.hashValue)"
        case .paragraph(let s): "p-\(String(s.characters).hashValue)"
        case .quote(let s): "q-\(String(s.characters).hashValue)"
        case .code(let s): "c-\(s.hashValue)"
        case .image(let url, _): "img-\(url.absoluteString)"
        }
    }
}

struct TopicReply: Identifiable, Hashable {
    struct Reward: Hashable {
        let points: Int
        let detail: String
    }

    let id: Int
    let floor: Int
    let parentFloor: Int?
    let replyRef: String
    let author: String
    let avatar: URL?
    let isOP: Bool
    let time: String
    let blocks: [ContentBlock]
    let likes: Int
    var reward: Reward? = nil
    var editURL: URL? = nil
    var deleteForm: DeleteActionForm? = nil
    var likeAction: ReplyLikeAction? = nil
}

struct TopicDetail {
    let id: Int
    let title: String
    let forum: String
    let forumID: Int?
    let author: String
    let authorUID: String
    let authorTitle: String
    let avatar: URL?
    let time: String
    let editedNote: String
    let views: String
    let repliesCount: Int
    let likes: Int
    let tags: [NodeTag]
    let blocks: [ContentBlock]
    let replies: [TopicReply]
    let repliesLoginRequired: Bool
    let recommendedNodes: [NodeTag]
    let currentPage: Int
    let totalPages: Int
    let nextPage: URL?
    var editURL: URL? = nil
    var deleteForm: DeleteActionForm? = nil
    var activities: [TopicActivity] = []
}

struct AccountProfile: Equatable {
    let id: Int
    let name: String
    let avatar: URL?
    let group: String
    let title: String
    let serial: String
    let stats: [String: String]
}

enum AccountState: Equatable {
    case unknown
    case guest
    case signedIn(AccountProfile)

    var userID: Int? {
        if case let .signedIn(profile) = self { return profile.id }
        return nil
    }
}

enum PointsViewKind: String, CaseIterable, Identifiable {
    case overview
    case history
    case issue
    case redeem

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "我的积分"
        case .history: "积分记录"
        case .issue: "生成支票"
        case .redeem: "提取支票"
        }
    }
    func path(_ userID: Int) -> String {
        "/user/\(userID)?tab=points_rewards&points_view=\(rawValue)"
    }
}

enum AttachmentFilter: String, CaseIterable, Identifiable {
    case all = ""
    case unreferenced = "unreferenced"
    case recycle = "recycle"

    var id: String { rawValue.isEmpty ? "all" : rawValue }
    var title: String {
        switch self {
        case .all: "全部附件"
        case .unreferenced: "未引用"
        case .recycle: "回收站"
        }
    }
    func path(_ userID: Int) -> String {
        rawValue.isEmpty ? "/user/\(userID)?tab=attachments" : "/user/\(userID)?tab=attachments&attachment_filter=\(rawValue)"
    }
}

enum ReviewStatusFilter: String, CaseIterable, Identifiable {
    case all = ""
    case pending = "pending"
    case approved = "approved"
    case rejected = "rejected"

    var id: String { rawValue.isEmpty ? "all" : rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .pending: "待审核"
        case .approved: "已审核"
        case .rejected: "未通过"
        }
    }
    func path(_ userID: Int) -> String {
        rawValue.isEmpty ? "/user/\(userID)?tab=special_reviews" : "/user/\(userID)?tab=special_reviews&special_review_status=\(rawValue)"
    }
}

enum NodeTabKind: String, CaseIterable, Identifiable {
    case topics
    case popular
    case recommended
    case latest
    case mine
    case followed

    var id: String { rawValue }
    var title: String {
        switch self {
        case .topics: "节点主题"
        case .popular: "热门"
        case .recommended: "推荐"
        case .latest: "最新"
        case .mine: "我的"
        case .followed: "管理"
        }
    }
    var path: String { "/nodes?tab=\(rawValue)" }
}

enum LeaderboardKind: String, CaseIterable, Identifiable {
    case points
    case replies
    case topics
    case checkin
    case donation
    case followers
    case activity

    var id: String { rawValue }
    var title: String {
        switch self {
        case .points: "富豪"
        case .replies: "评论"
        case .topics: "发帖"
        case .checkin: "签到"
        case .donation: "打赏"
        case .followers: "粉丝"
        case .activity: "活跃"
        }
    }
    var fullTitle: String { "\(title)榜" }
    var path: String { "/leaderboard?type=\(rawValue)" }
}

enum AppDirectorySort: String, CaseIterable, Identifiable {
    case popular
    case latest

    var id: String { rawValue }
    var title: String { self == .popular ? "热门应用" : "最新应用" }
    var path: String { self == .popular ? "/forum_oauth_apps?view=directory" : "/forum_oauth_apps?view=directory&sort=latest" }
}

struct PointsSummary: Equatable {
    let total: String
    let subtitle: String
}

struct StorageSummary: Equatable {
    let used: String
    let limit: String
    let available: String
    let percent: Double
    let note: String
}

struct DailyStar: Identifiable, Equatable {
    let heading: String
    let name: String
    let stat: String
    let userID: Int
    let avatar: URL?
    var id: String { "\(heading)-\(userID)" }
}

struct CommunityAnnouncement: Identifiable, Equatable {
    let title: String
    let url: URL
    var id: String { url.absoluteString }
}

struct LeaderboardEntry: Identifiable, Equatable {
    let rank: Int
    let name: String
    let group: String
    let count: String
    let avatar: URL?
    let url: URL?
    var isSelf: Bool = false
    var id: String { "\(isSelf ? "self-" : "")\(rank)-\(name)" }
}

struct LeaderboardPage {
    let podium: [LeaderboardEntry]
    let entries: [LeaderboardEntry]
    let selfEntry: LeaderboardEntry?
}

struct OAuthAppItem: Identifiable, Equatable {
    let name: String
    let heat: String
    let desc: String
    let author: String
    let avatar: URL?
    let launchURL: URL?
    var id: String { "\(name)-\(author)-\(launchURL?.absoluteString ?? "")" }
}

struct OAuthAppsPage {
    let apps: [OAuthAppItem]
    let next: URL?
}

struct CheckinStatus: Equatable {
    let checkedInToday: Bool
    let streakDays: String
    let totalDays: String
    let statusText: String
}

struct NodesPage {
    let nodes: [NodeTag]
    let posts: [Post]
    let next: URL?
}

enum AccountListKind: String, CaseIterable, Identifiable {
    case topics = "我的主题"
    case replies = "我的回帖"
    case favorites = "我的收藏"
    case notifications = "我的通知"
    case attachments = "我的附件"
    case reviews = "我的审核"
    case points = "我的积分"
    case rewards = "发帖奖励"
    case jubaopen = "聚宝记录"
    case followers = "我的粉丝"
    case following = "我的关注"
    case timeline = "关注动态"
    case footprint = "站内足迹"
    case nodes = "我的节点"

    var id: String { rawValue }

    func matches(_ url: URL, userID: Int) -> Bool {
        guard Community.isInternal(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        let expected = URLComponents(string: path(userID))!
        guard parts.path == expected.path else { return false }
        let optionalParams: Set<String>
        switch self {
        case .points: optionalParams = ["p", "points_view"]
        case .attachments: optionalParams = ["p", "attachment_filter"]
        case .reviews: optionalParams = ["p", "special_review_status"]
        default: optionalParams = ["p"]
        }
        let items = (parts.queryItems ?? []).filter { !optionalParams.contains($0.name) }
        let expectedItems = (expected.queryItems ?? []).filter { !optionalParams.contains($0.name) }
        return Set(items) == Set(expectedItems)
    }

    func path(_ id: Int) -> String {
        switch self {
        case .topics: "/user/\(id)?tab=topics"
        case .replies: "/user/\(id)?tab=replies"
        case .favorites: "/user/\(id)?tab=favorites"
        case .notifications: "/user/\(id)?tab=notifications"
        case .attachments: "/user/\(id)?tab=attachments"
        case .reviews: "/user/\(id)?tab=special_reviews"
        case .points: "/user/\(id)?tab=points_rewards"
        case .rewards: "/user/\(id)?tab=post_random_rewards"
        case .jubaopen: "/jubaopen_records"
        case .followers: "/index.php?sort=following&follow_view=followers&follow_uid=\(id)"
        case .following: "/index.php?sort=following&follow_view=following&follow_uid=\(id)"
        case .timeline: "/index.php?sort=following"
        case .footprint: "/unread_topic_notice_footprint"
        case .nodes: "/nodes?tab=mine"
        }
    }
}

struct AccountRecord: Equatable {
    let title: String
    let subtitle: String
    let value: String
    let url: URL?
    let avatar: URL?
    var meta: String = ""
    var badge: String = ""
    var isNegative: Bool = false
    var preview: URL? = nil
    var secondaryURL: URL? = nil
}

struct Page {
    var records: [AccountRecord] = []
    var pointsSummary: PointsSummary? = nil
    var storageSummary: StorageSummary? = nil
    var dailyStars: [DailyStar] = []
    var announcements: [CommunityAnnouncement] = []
    let account: AccountState
    let posts: [Post]
    let next: URL?
    let forumCounts: [Int: Int]
    let hotTopics: [HotPeriod: [HotTopic]]

    init(
        posts: [Post],
        next: URL?,
        forumCounts: [Int: Int] = [:],
        hotTopics: [HotPeriod: [HotTopic]] = [:],
        account: AccountState
    ) {
        self.account = account
        self.posts = posts
        self.next = next
        self.forumCounts = forumCounts
        self.hotTopics = hotTopics
    }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case lucky = "抽奖"
    case card = "发卡"
    case redPacket = "红包"
    case poll = "投票"
    case featured = "精华"

    var id: String { rawValue }

    func matches(_ post: Post) -> Bool {
        switch self {
        case .all: return true
        case .lucky: return post.statusTags.contains { $0.contains("抽奖") || $0.contains("开奖") }
        case .card: return post.statusTags.contains { $0.contains("发卡") || $0.contains("兑换") }
        case .redPacket: return post.statusTags.contains { $0.contains("红包") }
        case .poll: return post.statusTags.contains { $0.contains("投票") }
        case .featured: return post.statusTags.contains { $0.contains("精华") }
        }
    }
}

enum FeedSortOrder: String, CaseIterable, Identifiable {
    case latest = "默认排序"
    case replies = "最多回复"
    case views = "最多浏览"

    var id: String { rawValue }
}

struct FeedRows {
    private var ids = Set<Int>()
    private(set) var pins: [Post] = []
    private(set) var items: [Post] = []
    var isEmpty: Bool { ids.isEmpty }

    func filtered(
        hidePromotions: Bool,
        status: StatusFilter,
        sort: FeedSortOrder,
        mutedKeywords: [String]
    ) -> [Post] {
        let lowerMuted = mutedKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        let result = items.filter { post in
            if hidePromotions && post.isPromotion { return false }
            if !status.matches(post) { return false }
            if !lowerMuted.isEmpty {
                let haystack = "\(post.title) \(post.author) \(post.forum)".lowercased()
                if lowerMuted.contains(where: { haystack.contains($0) }) { return false }
            }
            return true
        }

        switch sort {
        case .latest: return result
        case .replies: return result.sorted { $0.replyCount > $1.replyCount }
        case .views: return result.sorted { $0.viewCount > $1.viewCount }
        }
    }

    func visiblePins(status: StatusFilter, mutedKeywords: [String]) -> [Post] {
        let lowerMuted = mutedKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return pins.filter { post in
            if !status.matches(post) { return false }
            if !lowerMuted.isEmpty {
                let haystack = "\(post.title) \(post.author) \(post.forum)".lowercased()
                if lowerMuted.contains(where: { haystack.contains($0) }) { return false }
            }
            return true
        }
    }

    mutating func append(_ posts: [Post]) {
        for post in posts where ids.insert(post.id).inserted {
            if post.isPinned {
                pins.append(post)
            } else {
                items.append(post)
            }
        }
    }
}

actor FeedCache {
    static let shared = FeedCache()
    private var revision = 0
    private var pages: [URL: (time: ContinuousClock.Instant, value: Page)] = [:]
    private var inFlight: [URL: (revision: Int, task: Task<Page, Error>)] = [:]
    private(set) var forumCounts: [Int: Int] = [:]
    private(set) var hotTopics: [HotPeriod: [HotTopic]] = [:]
    private(set) var recommendedNodes: [NodeTag] = []
    private(set) var dailyStars: [DailyStar] = []
    private(set) var announcements: [CommunityAnnouncement] = []

    func page(_ url: URL, refresh: Bool = false) async throws -> Page {
        if !refresh, let hit = pages[url], hit.time.duration(to: .now) < .seconds(45) {
            return hit.value
        }
        let started = revision
        let task: Task<Page, Error>
        if !refresh, let existing = inFlight[url], existing.revision == started {
            task = existing.task
        } else {
            let newTask = Task<Page, Error> {
                try await Community.load(url)
            }
            if !refresh {
                inFlight[url] = (started, newTask)
            }
            task = newTask
        }
        do {
            let value = try await task.value
            if !refresh, inFlight[url]?.revision == started {
                inFlight[url] = nil
            }
            try Task.checkCancellation()
            guard revision == started else { throw CancellationError() }
            pages[url] = (.now, value)
            if !value.forumCounts.isEmpty { forumCounts = value.forumCounts }
            if !value.hotTopics.isEmpty { hotTopics = value.hotTopics }
            if !value.dailyStars.isEmpty { dailyStars = value.dailyStars }
            if !value.announcements.isEmpty { announcements = value.announcements }
            if pages.count > 8, let oldest = pages.min(by: { $0.value.time < $1.value.time }) {
                pages[oldest.key] = nil
            }
            return value
        } catch {
            if !refresh, inFlight[url]?.revision == started {
                inFlight[url] = nil
            }
            throw error
        }
    }

    func peekDirectory() -> (counts: [Int: Int], hot: [HotPeriod: [HotTopic]], nodes: [NodeTag], stars: [DailyStar], announcements: [CommunityAnnouncement]) {
        (forumCounts, hotTopics, recommendedNodes, dailyStars, announcements)
    }

    func loadNodes(refresh: Bool = false) async throws -> [NodeTag] {
        if !refresh && !recommendedNodes.isEmpty { return recommendedNodes }
        let started = revision
        let nodes = try await Community.loadRecommendedNodes()
        guard revision == started else { throw CancellationError() }
        recommendedNodes = nodes
        return nodes
    }

    func checkForNewCount(at url: URL, knownIDs: Set<Int>, knownReplyCounts: [Int: Int] = [:]) async -> Int {
        guard !knownIDs.isEmpty else { return 0 }
        do {
            let fresh = try await page(url, refresh: true)
            return fresh.posts.filter { post in
                guard !post.isPinned else { return false }
                if !knownIDs.contains(post.id) { return true }
                if let prevReplies = knownReplyCounts[post.id], post.replyCount > prevReplies {
                    return true
                }
                return false
            }.count
        } catch {
            return 0
        }
    }

    func clear() {
        revision += 1
        for entry in inFlight.values { entry.task.cancel() }
        inFlight.removeAll()
        pages.removeAll()
        forumCounts.removeAll()
        hotTopics.removeAll()
        recommendedNodes.removeAll()
        dailyStars.removeAll()
        announcements.removeAll()
    }
}

private final class InternalRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let onRedirect: ((String) -> Void)?

    init(onRedirect: ((String) -> Void)? = nil) {
        self.onRedirect = onRedirect
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var hasSetCookie = false
        if let source = response.url, Community.isInternal(source) {
            hasSetCookie = Community.mergeCookies(from: response, for: source)
        }
        guard let target = request.url, Community.isInternal(target) else {
            onRedirect?("\(response.statusCode)->external")
            completionHandler(nil)
            return
        }
        let hasResult = target.query?.contains("result=") == true
        let targetPath = target.path.isEmpty ? "/" : target.path
        onRedirect?("\(response.statusCode)->\(targetPath)\(hasResult ? "?result=*" : "")\(hasSetCookie ? "[+c]" : "")")
        var next = request
        if next.httpMethod?.uppercased() == "GET" {
            next.httpBody = nil
            next.setValue(nil, forHTTPHeaderField: "Content-Type")
            next.setValue(nil, forHTTPHeaderField: "Origin")
        }
        next.httpShouldHandleCookies = false
        next.setValue(nil, forHTTPHeaderField: "Cookie")
        if let header = Community.currentCookieHeader(for: target) {
            next.setValue(header, forHTTPHeaderField: "Cookie")
        }
        completionHandler(next)
    }
}

enum Community {
    static let home = URL(string: "https://linux.sb/")!
    static let loggedInCookieFlagKey = "hasLoggedInWeb"
    private static let cookieLock = NSLock()
    private static var syncedCookies: [HTTPCookie] = []
    private static var hasSyncedThisLaunch = false
    private static let redirectDelegate = InternalRedirectDelegate()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }()

    static func url(_ path: String) -> URL {
        URL(string: path, relativeTo: home)!.absoluteURL
    }

    static func isInternal(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == home.host?.lowercased() && (url.port == nil || url.port == 443)
    }

    static func isAllowedCookieDomain(_ rawDomain: String) -> Bool {
        let domain = rawDomain.lowercased().trimmingCharacters(in: .whitespaces)
        return domain == "linux.sb" || domain == ".linux.sb"
    }

    static func formatCount(_ value: Int) -> String {
        if value >= 1000 {
            return String(format: "%.1fk", Double(value) / 1000.0)
        }
        return "\(value)"
    }

    static func formatCount(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard let value = Int(digits) else { return raw }
        return formatCount(value)
    }

    static func friendlyError(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "当前无网络连接，请检查网络后重试"
            case .timedOut:
                return "请求超时，请稍后重试"
            case .cannotParseResponse:
                return "页面结构有变化或登录已过期，可下拉刷新或切换网页版查看"
            case .userAuthenticationRequired:
                return "登录状态已过期，请重新登录后重试"
            default:
                break
            }
        }
        return error.localizedDescription.isEmpty ? "加载失败，请稍后重试" : error.localizedDescription
    }

    static func shortTime(_ raw: String) -> String {
        raw.replacingOccurrences(of: "分钟前", with: "分钟")
            .replacingOccurrences(of: "小时前", with: "小时")
            .replacingOccurrences(of: "天前", with: "天")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    @MainActor static func syncCookiesFromWebKit() async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let now = Date()
        let filtered = cookies.filter { cookie in
            guard isAllowedCookieDomain(cookie.domain) else { return false }
            if let expires = cookie.expiresDate, expires < now { return false }
            return true
        }
        UserDefaults.standard.set(!filtered.isEmpty, forKey: loggedInCookieFlagKey)
        return cookieLock.withLock {
            let changed = cookieHeader(for: home, cookies: syncedCookies) != cookieHeader(for: home, cookies: filtered)
            syncedCookies = filtered
            hasSyncedThisLaunch = true
            return changed
        }
    }

    static func ensureCookiesSyncedIfNeeded() async {
        let needsSync = UserDefaults.standard.bool(forKey: loggedInCookieFlagKey) && cookieLock.withLock { !hasSyncedThisLaunch }
        if needsSync {
            await syncCookiesFromWebKit()
        }
    }

    @discardableResult
    fileprivate static func mergeCookies(from response: HTTPURLResponse, for url: URL) -> Bool {
        guard isInternal(url),
              let headers = response.allHeaderFields as? [String: String] else { return false }
        let incoming = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).filter {
            isAllowedCookieDomain($0.domain)
        }
        guard !incoming.isEmpty else { return false }
        let now = Date()
        cookieLock.withLock {
            for cookie in incoming {
                syncedCookies.removeAll {
                    $0.name == cookie.name &&
                    $0.domain.lowercased() == cookie.domain.lowercased() &&
                    $0.path == cookie.path
                }
                if let expires = cookie.expiresDate, expires <= now { continue }
                syncedCookies.append(cookie)
            }
        }
        return true
    }

    fileprivate static func currentCookieHeader(for url: URL) -> String? {
        let cookies = cookieLock.withLock { syncedCookies }
        return cookieHeader(for: url, cookies: cookies)
    }

    static func cookieHeader(for url: URL, cookies: [HTTPCookie]) -> String? {
        guard isInternal(url) else { return nil }
        let now = Date()
        let path = url.path.isEmpty ? "/" : url.path
        let isHTTPS = url.scheme?.lowercased() == "https"
        let matching = cookies.filter { cookie in
            guard isAllowedCookieDomain(cookie.domain) else { return false }
            if cookie.isSecure && !isHTTPS { return false }
            if let expires = cookie.expiresDate, expires < now { return false }
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            return path == cookiePath || path.hasPrefix(cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/")
        }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private static func makeRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        if let header = currentCookieHeader(for: url) {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    static func unwrapRedirect(_ raw: String, relativeTo base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL else { return nil }
        if isInternal(url), url.path == "/jump" {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let target = components.queryItems?.first(where: { $0.name == "to" })?.value,
                  let targetURL = URL(string: target),
                  ["http", "https"].contains(targetURL.scheme?.lowercased() ?? "") else {
                return nil
            }
            return targetURL
        }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    static func loadHTML(_ url: URL) async throws -> (Data, URL) {
        await ensureCookiesSyncedIfNeeded()
        let (data, response) = try await session.data(for: makeRequest(for: url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return (data, location)
    }

    static func post(_ url: URL, contentType: String, body: Data, referer: URL? = nil, ajax: Bool = false) async throws -> (data: Data, location: URL, statusCode: Int) {
        guard isInternal(url) else { throw URLError(.unsupportedURL) }
        await ensureCookiesSyncedIfNeeded()
        var request = makeRequest(for: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("https://linux.sb", forHTTPHeaderField: "Origin")
        request.setValue((referer ?? home).absoluteString, forHTTPHeaderField: "Referer")
        if ajax {
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, let location = http.url, isInternal(location) else {
            throw URLError(.badServerResponse)
        }
        mergeCookies(from: http, for: location)
        try Task.checkCancellation()
        return (data, location, http.statusCode)
    }

    static func postForm(_ url: URL, contentType: String, body: Data, referer: URL? = nil) async throws -> (data: Data, location: URL, statusCode: Int, trace: [String]) {
        guard isInternal(url) else { throw URLError(.unsupportedURL) }
        await ensureCookiesSyncedIfNeeded()
        var request = makeRequest(for: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("https://linux.sb", forHTTPHeaderField: "Origin")
        request.setValue((referer ?? home).absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let lock = NSLock()
        var hops: [String] = []
        let delegate = InternalRedirectDelegate { hop in
            lock.withLock { hops.append(hop) }
        }
        let (data, response) = try await session.data(for: request, delegate: delegate)
        _ = delegate
        guard let http = response as? HTTPURLResponse, let location = http.url, isInternal(location) else {
            throw URLError(.badServerResponse)
        }
        mergeCookies(from: http, for: location)
        try Task.checkCancellation()
        let trace = lock.withLock { hops }
        return (data, location, http.statusCode, trace)
    }

    static func load(_ url: URL, accountList: AccountListKind? = nil, userID: Int? = nil) async throws -> Page {
        let (data, location) = try await loadHTML(url)
        let page = try parse(data, at: location)
        if let accountList, let userID, page.account.userID == userID, !accountList.matches(location, userID: userID) {
            throw URLError(.cannotParseResponse)
        }
        return page
    }

    static func loadTopic(_ url: URL, page: Int = 1) async throws -> TopicDetail {
        await ensureCookiesSyncedIfNeeded()
        let target: URL
        if page > 1 {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            var items = (comps?.queryItems ?? []).filter { $0.name != "p" }
            items.append(URLQueryItem(name: "p", value: "\(page)"))
            comps?.queryItems = items
            target = comps?.url ?? url
        } else {
            target = url
        }
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return try parseTopic(data, at: location, requestedPage: page)
    }

    static func loadRecommendedNodes() async throws -> [NodeTag] {
        await ensureCookiesSyncedIfNeeded()
        let target = url("/nodes?tab=recommended")
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return parseNodeLinks(data, at: location)
    }

    static func parse(_ data: Data, at url: URL) throws -> Page {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { throw URLError(.cannotParseResponse) }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { throw URLError(.cannotParseResponse) }
        defer { xmlXPathFreeContext(context) }

        var queries: [String: xmlXPathCompExprPtr] = [:]
        defer { for query in queries.values { xmlXPathFreeCompExpr(query) } }
        func text(_ path: String, on node: xmlNodePtr? = nil) -> String {
            let prev = context.pointee.node
            if let node { context.pointee.node = node }
            defer { if node != nil { context.pointee.node = prev } }
            if queries[path] == nil { queries[path] = xmlXPathCompile("string(\(path))") }
            guard let query = queries[path], let result = xmlXPathCompiledEval(query, context) else { return "" }
            defer { xmlXPathFreeObject(result) }
            guard let value = result.pointee.stringval else { return "" }
            return String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let href = text("//div[@class='pagination']//a[normalize-space(.)='下一页']/@href")
        let next = href.isEmpty ? nil : URL(string: href, relativeTo: url)?.absoluteURL

        let account: AccountState = {
            guard isInternal(url) else { return .unknown }
            let menu = "//*[contains(concat(' ',normalize-space(@class),' '),' app-experience-action-grid ')]"
            let header = "//aside//*[contains(concat(' ',normalize-space(@class),' '),' user-header-info ')]"
            let user = "\(header)//a[contains(concat(' ',normalize-space(@class),' '),' user-name ')]"
            let path = text("\(user)/@href")
            if text("\(menu)//form[@action='/logout']/@action") == "/logout",
               path.hasPrefix("/user/"), let id = Int(path.dropFirst(6)), id > 0 {
                let name = text(user)
                let src = text("\(header)//img[@class='avatar-img']/@src")
                let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: url)?.absoluteURL
                var stats: [String: String] = [:]
                for key in ["points", "wallet", "followers", "following", "topics", "replies"] {
                    let value = text("//aside//a[@data-user-follow-stat='\(key)']/b")
                    if !value.isEmpty { stats[key] = value }
                }
                return .signedIn(AccountProfile(
                    id: id, name: name.isEmpty ? "社区账号" : name,
                    avatar: avatar?.scheme == "https" ? avatar : nil,
                    group: text("\(header)//span[@class='user-uid-badge-group-name']"),
                    title: text("\(header)//span[@class='gacha-title-name']"),
                    serial: text("\(header)//span[@class='gacha-title-rarity']"), stats: stats
                ))
            }
            let guestLink = text("\(menu)//a[@href='/login']/@href | //*[contains(concat(' ',normalize-space(@class),' '),' bar-right ')]//a[@href='/login']/@href")
            return guestLink == "/login" ? .guest : .unknown
        }()
        let listKind: AccountListKind? = {
            guard let id = account.userID, ["/user/\(id)", "/index.php", "/nodes", "/unread_topic_notice_footprint", "/jubaopen_records"].contains(url.path) else { return nil }
            return AccountListKind.allCases.first { $0.matches(url, userID: id) }
        }()
        let forumCounts = listKind == nil ? parseForumCounts(context: context, text: { text($0, on: $1) }) : [:]
        let hotTopics = listKind == nil ? parseHotTopics(context: context, text: { text($0, on: $1) }) : [:]
        let dailyStars = listKind == nil ? parseDailyStars(context: context, text: { text($0, on: $1) }, baseURL: url) : []
        let announcements = listKind == nil ? parseAnnouncements(context: context, text: { text($0, on: $1) }, baseURL: url) : []

        let pointsSummary: PointsSummary? = {
            guard listKind == .points else { return nil }
            let box = "//section[contains(concat(' ',normalize-space(@class),' '),' points-rewards-check ')]"
            let total = text("\(box)/strong")
            guard !total.isEmpty else { return nil }
            return PointsSummary(total: total, subtitle: text("\(box)/b"))
        }()

        let storageSummary: StorageSummary? = {
            guard listKind == .attachments else { return nil }
            let box = "//section[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage ')]"
            let used = text("\(box)//div[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage-stats ')]/div[1]/strong")
            let limit = text("\(box)//div[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage-stats ')]/div[2]/strong")
            let available = text("\(box)//div[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage-stats ')]/div[3]/strong")
            guard !limit.isEmpty || !used.isEmpty else { return nil }
            let style = text("\(box)//div[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage-meter ')]/span/@style")
            let pct = style.range(of: #"[\d.]+"#, options: .regularExpression).flatMap { Double(style[$0]) } ?? 0
            let note = text("\(box)//div[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-storage-head ')]//p")
            return StorageSummary(used: used, limit: limit, available: available, percent: max(0, min(100, pct)), note: note)
        }()

        let rowXPath: String
        switch listKind {
        case .reviews:
            rowXPath = "//li[contains(concat(' ',normalize-space(@class),' '),' community-lottery-special-review-item ')]"
        case .jubaopen:
            rowXPath = "//div[contains(concat(' ',normalize-space(@class),' '),' jubaopen-record ')]"
        default:
            rowXPath = "//li[contains(concat(' ',@class,' '),' post-item ')]"
        }

        guard let rows = xmlXPathEvalExpression(rowXPath, context) else {
            throw URLError(.cannotParseResponse)
        }
        defer { xmlXPathFreeObject(rows) }
        guard let nodes = rows.pointee.nodesetval?.pointee, nodes.nodeNr > 0 else {
            var empty = Page(posts: [], next: nil, forumCounts: forumCounts, hotTopics: hotTopics, account: account)
            empty.pointsSummary = pointsSummary
            empty.storageSummary = storageSummary
            empty.dailyStars = dailyStars
            empty.announcements = announcements
            return empty
        }

        let safeNext = next.flatMap { isInternal($0) && $0 != url ? $0 : nil }
        if let listKind, ![.topics, .favorites, .timeline, .footprint].contains(listKind) {
            var page = Page(posts: [], next: safeNext, account: account)
            page.pointsSummary = pointsSummary
            page.storageSummary = storageSummary
            for index in 0..<Int(nodes.nodeNr) {
                try Task.checkCancellation()
                let row = nodes.nodeTab[index]!
                if let record = accountRecord(listKind, baseURL: url, text: { text($0, on: row) }) {
                    page.records.append(record)
                }
            }
            return page
        }

        var seen = Set<Int>()
        let posts = try (0..<Int(nodes.nodeNr)).compactMap { index -> Post? in
            try Task.checkCancellation()
            let row = nodes.nodeTab[index]!
            let path = text(".//a[@class='post-title']/@href", on: row)
            let title = text(".//a[@class='post-title']", on: row)
            guard path.hasPrefix("/topic/"), let topicURL = URL(string: path, relativeTo: url),
                  let id = Int(topicURL.path.dropFirst(7)), id > 0,
                  !title.isEmpty, seen.insert(id).inserted else { return nil }
            let src = text(".//div[@class='post-avatar']//img/@src", on: row)
            let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: url)?.absoluteURL
            let forumHref = text(".//a[@class='post-forum-badge']/@href", on: row)
            let forumID = forumHref.hasPrefix("/forum/") ? Int(forumHref.dropFirst(7)) : nil
            let meta = ".//div[@class='post-meta']"
            let stats = ".//div[@class='post-list-stats']/span"
            let mobileReplies = text("\(meta)//span[@class='post-list-mobile-replies']", on: row)
            let desktopReplies = text("\(stats)[1]/strong", on: row)
            let replies = desktopReplies.isEmpty ? mobileReplies : desktopReplies
            let badge = text(".//span[starts-with(@class,'topic-badge ')]", on: row)

            var statusTags: [String] = []
            let tagXPath = ".//div[contains(concat(' ',@class,' '),' post-title-row ')]//span[contains(@class,'status') or contains(@class,'poll-vote-badge') or contains(@class,'featured-badge') or contains(@class,'virtual-card-list-price') or contains(concat(' ',normalize-space(@class),' '),' jubaopen-title-badge ')]"
            let savedNode = context.pointee.node
            context.pointee.node = row
            if let tagObj = xmlXPathEvalExpression(tagXPath, context) {
                if let tagNodes = tagObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(tagNodes.nodeNr) {
                        if let raw = xmlNodeGetContent(tagNodes.nodeTab[i]) {
                            let label = String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)
                            xmlFree(raw)
                            if !label.isEmpty && label != badge && !statusTags.contains(label) && statusTags.count < 3 {
                                statusTags.append(label)
                            }
                        }
                    }
                }
                xmlXPathFreeObject(tagObj)
            }
            var maxPage = 1
            if let pObj = xmlXPathEvalExpression(".//span[@class='topic-pages']//a", context) {
                if let pNodes = pObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(pNodes.nodeNr) {
                        if let raw = xmlNodeGetContent(pNodes.nodeTab[i]) {
                            let n = Int(String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
                            xmlFree(raw)
                            if n > maxPage { maxPage = n }
                        }
                    }
                }
                xmlXPathFreeObject(pObj)
            }
            context.pointee.node = savedNode

            return Post(
                id: id,
                title: title,
                author: text("\(meta)//a[starts-with(@href,'/user/')]", on: row),
                avatar: avatar?.scheme == "https" ? avatar : nil,
                forum: text(".//a[@class='post-forum-badge']", on: row),
                forumID: forumID,
                activity: text("\(meta)/a[contains(@href,'replyid')]/span[last()] | \(meta)/span[@data-performance-time] | \(meta)/span[last()][not(@class) and not(*)]", on: row),
                replies: replies.isEmpty ? "0" : replies,
                views: text("\(stats)[2]/strong", on: row),
                badge: badge,
                statusTags: statusTags,
                pageCount: maxPage
            )
        }
        var result = Page(
            posts: posts,
            next: safeNext,
            forumCounts: forumCounts,
            hotTopics: hotTopics,
            account: account
        )
        result.dailyStars = dailyStars
        result.announcements = announcements
        return result
    }

    private static func accountRecord(_ kind: AccountListKind, baseURL: URL, text: (String) -> String) -> AccountRecord? {
        let title: String
        let subtitle: String
        let href: String
        var value = ""
        var meta = ""
        var badge = ""
        var isNegative = false
        var avatar: URL?
        var preview: URL?
        var secondaryURL: URL?

        func resolveInternal(_ raw: String) -> URL? {
            guard !raw.isEmpty, let target = URL(string: raw, relativeTo: baseURL)?.absoluteURL else { return nil }
            return isInternal(target) ? target : nil
        }

        func resolveHTTPS(_ raw: String) -> URL? {
            guard !raw.isEmpty, let target = URL(string: raw, relativeTo: baseURL)?.absoluteURL, target.scheme?.lowercased() == "https" else { return nil }
            return target
        }

        switch kind {
        case .replies:
            title = text(".//a[@class='post-title']")
            subtitle = text(".//div[@class='profile-reply-excerpt']")
            href = text(".//a[@class='post-title']/@href")
            value = text(".//span[@data-performance-time]")
        case .notifications:
            let actor = text(".//div[contains(concat(' ',normalize-space(@class),' '),' notification-head ')]//a[@class='post-title']")
            let rawBadge = text(".//span[contains(concat(' ',normalize-space(@class),' '),' notification-kind ')]")
            let body = text("normalize-space(.//div[contains(concat(' ',normalize-space(@class),' '),' notification-content ')])")
            let topicHref = text(".//div[contains(concat(' ',normalize-space(@class),' '),' notification-content ')]//a[starts-with(@href,'/topic/')][1]/@href")
            let dmHref = text(".//a[contains(@href,'/direct_messages')][1]/@href")
            let actorHref = text(".//div[contains(concat(' ',normalize-space(@class),' '),' notification-head ')]//a[@class='post-title']/@href")
            let dmURL = resolveInternal(dmHref)
            let isDirect = topicHref.isEmpty && dmURL != nil && !body.contains("社区治理")
            badge = isDirect ? "私信" : rawBadge
            title = actor.isEmpty ? (badge.isEmpty ? "系统通知" : badge) : actor
            subtitle = body
            value = text(".//div[@class='post-meta']/span[1]")
            href = !topicHref.isEmpty ? topicHref : (isDirect ? (dmURL?.absoluteString ?? dmHref) : actorHref)
            secondaryURL = resolveInternal(actorHref)
            avatar = resolveHTTPS(text(".//img[@class='avatar-img']/@src"))
        case .attachments:
            title = text(".//span[@class='attachment-upload-detail-name']")
            let m = ".//div[@class='attachment-upload-detail-meta']"
            subtitle = [text("\(m)/span[1]"), text("\(m)/span[2]"), text("\(m)/time")].filter { !$0.isEmpty }.joined(separator: " · ")
            meta = text("normalize-space(.//div[@class='attachment-upload-detail-references'])")
            href = text(".//a[@class='attachment-upload-detail-file']/@href")
            preview = resolveHTTPS(text(".//img[contains(concat(' ',normalize-space(@class),' '),' attachment-upload-preview ')]/@src"))
            secondaryURL = resolveInternal(text(".//div[@class='attachment-upload-detail-references']//a[@href][1]/@href"))
        case .reviews:
            title = text(".//strong/a")
            href = text(".//strong/a/@href")
            let m = ".//div[contains(concat(' ',normalize-space(@class),' '),' community-lottery-special-review-meta ')]"
            let parts = (1...6).map { text("\(m)/span[\($0)]") }.filter { !$0.isEmpty }
            badge = parts.first ?? ""
            subtitle = parts.dropFirst().joined(separator: " · ")
        case .points:
            title = text(".//strong[@class='points-rewards-reason']")
            let topic = text(".//a[@class='points-rewards-topic']")
            let time = text(".//time")
            subtitle = topic
            meta = time
            let num = text(".//span[contains(@class,'points-rewards-change-value')]/b")
            let unit = text(".//span[contains(@class,'points-rewards-change-value')]/small")
            value = [num, unit].filter { !$0.isEmpty }.joined(separator: " ")
            isNegative = num.hasPrefix("-")
            href = text(".//a[@class='points-rewards-topic']/@href")
        case .rewards:
            let head = text(".//div[contains(concat(' ',normalize-space(@class),' '),' post-random-rewards-detail-main ')]/strong")
            let chunks = head.components(separatedBy: " · ")
            if chunks.count >= 2 {
                value = chunks[0]
                title = chunks.dropFirst().joined(separator: " · ")
            } else {
                title = head
            }
            let topic = text(".//a[@class='post-random-rewards-topic']")
            let range = text(".//div[contains(concat(' ',normalize-space(@class),' '),' post-random-rewards-detail-meta ')]/span[1]")
            let time = text(".//time")
            subtitle = topic
            meta = [range, time].filter { !$0.isEmpty }.joined(separator: " · ")
            href = text(".//a[@class='post-random-rewards-topic']/@href")
        case .jubaopen:
            value = text("./strong")
            title = text("./span[2]")
            subtitle = text("./span[1]")
            isNegative = value.hasPrefix("-")
            href = ""
        case .followers, .following:
            title = text(".//a[@class='user-follow-user-name']")
            subtitle = text(".//span[contains(@class,'user-uid-badge')]")
            href = text(".//a[@class='user-follow-user-name']/@href")
            avatar = resolveHTTPS(text(".//img[@class='avatar-img']/@src"))
        case .nodes:
            title = text("normalize-space(.//a[contains(@class,'post-title')])")
            subtitle = text("normalize-space(.//div[contains(@class,'post-meta')])")
            meta = text("normalize-space(.//div[contains(@class,'node-card-desc')])")
            href = text(".//a[contains(@class,'post-title')]/@href")
        default: return nil
        }
        guard !title.isEmpty else { return nil }
        return AccountRecord(
            title: title, subtitle: subtitle, value: value,
            url: resolveInternal(href), avatar: avatar,
            meta: meta, badge: badge, isNegative: isNegative,
            preview: preview, secondaryURL: secondaryURL
        )
    }

    private static func parseDailyStars(context: xmlXPathContextPtr, text: (String, xmlNodePtr?) -> String, baseURL: URL) -> [DailyStar] {
        var stars: [DailyStar] = []
        guard let obj = xmlXPathEvalExpression("//div[contains(concat(' ',normalize-space(@class),' '),' daily_star_item ')]", context) else { return stars }
        defer { xmlXPathFreeObject(obj) }
        guard let nodes = obj.pointee.nodesetval?.pointee else { return stars }
        for i in 0..<Int(nodes.nodeNr) {
            let item = nodes.nodeTab[i]!
            let heading = text(".//div[contains(@class,'daily_star_heading')]//strong", item)
            let href = text(".//a[contains(@class,'daily_star_user')]/@href", item)
            let name = text(".//span[contains(@class,'daily_star_info')]/strong", item)
            let stat = text("normalize-space(.//span[contains(@class,'daily_star_info')]/span)", item)
            let src = text(".//img[@class='avatar-img']/@src", item)
            let avatar = src.isEmpty ? nil : URL(string: src, relativeTo: baseURL)?.absoluteURL
            if href.hasPrefix("/user/"), let uid = Int(href.dropFirst(6)), !name.isEmpty {
                stars.append(DailyStar(heading: heading, name: name, stat: stat, userID: uid, avatar: avatar?.scheme == "https" ? avatar : nil))
            }
        }
        return stars
    }

    private static func parseAnnouncements(context: xmlXPathContextPtr, text: (String, xmlNodePtr?) -> String, baseURL: URL) -> [CommunityAnnouncement] {
        var items: [CommunityAnnouncement] = []
        guard let obj = xmlXPathEvalExpression("//ul[contains(concat(' ',normalize-space(@class),' '),' forum-enhancements-announcement-links ')]/li/a", context) else { return items }
        defer { xmlXPathFreeObject(obj) }
        guard let nodes = obj.pointee.nodesetval?.pointee else { return items }
        for i in 0..<Int(nodes.nodeNr) {
            let a = nodes.nodeTab[i]!
            let title = text("normalize-space(.)", a)
            let href = text("./@href", a)
            if !title.isEmpty, let target = URL(string: href, relativeTo: baseURL)?.absoluteURL,
               ["http", "https"].contains(target.scheme?.lowercased() ?? "") {
                items.append(CommunityAnnouncement(title: title, url: target))
            }
        }
        return items
    }

    static func loadLeaderboard(_ kind: LeaderboardKind) async throws -> LeaderboardPage {
        await ensureCookiesSyncedIfNeeded()
        let target = url(kind.path)
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return parseLeaderboard(data, at: location)
    }

    static func parseLeaderboard(_ data: Data, at url: URL) -> LeaderboardPage {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { return LeaderboardPage(podium: [], entries: [], selfEntry: nil) }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { return LeaderboardPage(podium: [], entries: [], selfEntry: nil) }
        defer { xmlXPathFreeContext(context) }

        func text(_ expr: String, on node: xmlNodePtr?) -> String {
            let prev = context.pointee.node
            if let node { context.pointee.node = node }
            defer { if node != nil { context.pointee.node = prev } }
            guard let res = xmlXPathEvalExpression("string(\(expr))", context) else { return "" }
            defer { xmlXPathFreeObject(res) }
            guard let val = res.pointee.stringval else { return "" }
            return String(cString: val).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func resolve(_ raw: String) -> URL? {
            guard !raw.isEmpty, let u = URL(string: raw, relativeTo: url)?.absoluteURL else { return nil }
            return u
        }

        var podium: [LeaderboardEntry] = []
        if let pObj = xmlXPathEvalExpression("//a[contains(concat(' ',normalize-space(@class),' '),' leaderboard-podium-col ')]", context) {
            defer { xmlXPathFreeObject(pObj) }
            if let set = pObj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let a = set.nodeTab[i]!
                    let rank = Int(text(".//div[contains(@class,'leaderboard-podium-step')]/span", on: a).filter(\.isNumber)) ?? (i + 1)
                    let name = text(".//span[contains(@class,'leaderboard-podium-name')]", on: a)
                    let group = text(".//span[contains(@class,'leaderboard-podium-group')]", on: a)
                    let count = text(".//span[contains(@class,'leaderboard-podium-count')]", on: a)
                    let avatar = resolve(text(".//img/@src", on: a))
                    let href = resolve(text("./@href", on: a))
                    if !name.isEmpty {
                        podium.append(LeaderboardEntry(
                            rank: rank, name: name, group: group, count: count,
                            avatar: avatar?.scheme == "https" ? avatar : nil,
                            url: href.flatMap { isInternal($0) ? $0 : nil }
                        ))
                    }
                }
            }
        }
        podium.sort { $0.rank < $1.rank }

        var entries: [LeaderboardEntry] = []
        var selfEntry: LeaderboardEntry?
        if let lObj = xmlXPathEvalExpression("//*[contains(concat(' ',normalize-space(@class),' '),' leaderboard-item ')]", context) {
            defer { xmlXPathFreeObject(lObj) }
            if let set = lObj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let row = set.nodeTab[i]!
                    let cls = attr(row, "class")
                    let isSelf = cls.contains("leaderboard-self-item")
                    let rank = Int(text(".//span[contains(@class,'leaderboard-rank-badge')]", on: row).filter(\.isNumber)) ?? 0
                    let name = text(".//span[contains(@class,'leaderboard-name')]", on: row)
                    let group = text(".//span[contains(@class,'leaderboard-group')]", on: row)
                    let count = text(".//span[contains(@class,'leaderboard-count')]", on: row)
                    let avatar = resolve(text(".//img/@src", on: row))
                    let href = resolve(text("./@href", on: row))
                    guard !name.isEmpty else { continue }
                    let entry = LeaderboardEntry(
                        rank: rank, name: name, group: group, count: count,
                        avatar: avatar?.scheme == "https" ? avatar : nil,
                        url: href.flatMap { isInternal($0) ? $0 : nil },
                        isSelf: isSelf
                    )
                    if isSelf {
                        selfEntry = entry
                    } else {
                        entries.append(entry)
                    }
                }
            }
        }
        return LeaderboardPage(podium: podium, entries: entries, selfEntry: selfEntry)
    }

    static func loadOAuthApps(sort: AppDirectorySort, pageURL: URL? = nil) async throws -> OAuthAppsPage {
        await ensureCookiesSyncedIfNeeded()
        let target = pageURL ?? url(sort.path)
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return parseOAuthApps(data, at: location)
    }

    static func parseOAuthApps(_ data: Data, at url: URL) -> OAuthAppsPage {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { return OAuthAppsPage(apps: [], next: nil) }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { return OAuthAppsPage(apps: [], next: nil) }
        defer { xmlXPathFreeContext(context) }

        func text(_ expr: String, on node: xmlNodePtr?) -> String {
            let prev = context.pointee.node
            if let node { context.pointee.node = node }
            defer { if node != nil { context.pointee.node = prev } }
            guard let res = xmlXPathEvalExpression("string(\(expr))", context) else { return "" }
            defer { xmlXPathFreeObject(res) }
            guard let val = res.pointee.stringval else { return "" }
            return String(cString: val).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let nextHref = text("//div[@class='pagination']//a[normalize-space(.)='下一页']/@href", on: nil)
        let nextURL = nextHref.isEmpty ? nil : URL(string: nextHref, relativeTo: url)?.absoluteURL

        var apps: [OAuthAppItem] = []
        if let obj = xmlXPathEvalExpression("//li[contains(concat(' ',normalize-space(@class),' '),' forum-oauth-client ')]", context) {
            defer { xmlXPathFreeObject(obj) }
            if let set = obj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let li = set.nodeTab[i]!
                    let name = text(".//div[contains(@class,'forum-oauth-client-head')]/strong", on: li)
                    let heat = text(".//div[contains(@class,'forum-oauth-client-head')]/small", on: li)
                    let desc = text("./p[1]", on: li)
                    let author = text(".//span[contains(@class,'forum-oauth-author-name')]", on: li)
                    let avatarRaw = text(".//img[contains(@class,'forum-oauth-author-avatar')]/@src", on: li)
                    let avatar = avatarRaw.isEmpty ? nil : URL(string: avatarRaw, relativeTo: url)?.absoluteURL
                    let launchRaw = text(".//a[contains(@class,'btn')]/@href", on: li)
                    let launchURL = unwrapRedirect(launchRaw, relativeTo: url)
                    if !name.isEmpty {
                        apps.append(OAuthAppItem(
                            name: name, heat: heat, desc: desc, author: author,
                            avatar: avatar?.scheme == "https" ? avatar : nil,
                            launchURL: launchURL
                        ))
                    }
                }
            }
        }
        return OAuthAppsPage(apps: apps, next: nextURL.flatMap { isInternal($0) && $0 != url ? $0 : nil })
    }

    static func loadCheckinStatus() async throws -> CheckinStatus? {
        await ensureCookiesSyncedIfNeeded()
        let target = url("/daily_checkin")
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { return nil }
        try Task.checkCancellation()
        return parseCheckinStatus(data)
    }

    static func parseCheckinStatus(_ data: Data) -> CheckinStatus? {
        var status: CheckinStatus?
        NativeHTML.withXML(data) { _, text in
            let body = text("normalize-space(//div[contains(@class,'main-panel')])", nil)
            guard body.contains("每日签到") else { return }
            let checkedIn = body.contains("今天已签到") || body.contains("已完成")
            let streak = body.range(of: #"(\d+)\s*连续天数"#, options: .regularExpression).map { String(body[$0]).filter(\.isNumber) } ?? ""
            let total = body.range(of: #"(\d+)\s*累计签到"#, options: .regularExpression).map { String(body[$0]).filter(\.isNumber) } ?? ""
            status = CheckinStatus(
                checkedInToday: checkedIn,
                streakDays: streak,
                totalDays: total,
                statusText: checkedIn ? "今日已签到" : "去签到"
            )
        }
        return status
    }

    static func loadNodesPage(_ tab: NodeTabKind, pageURL: URL? = nil) async throws -> NodesPage {
        await ensureCookiesSyncedIfNeeded()
        let target = pageURL ?? url(tab.path)
        let (data, response) = try await session.data(for: makeRequest(for: target))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let location = http.url, isInternal(location) else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return parseNodesPage(data, at: location, tab: tab)
    }

    static func parseNodesPage(_ data: Data, at url: URL, tab: NodeTabKind) -> NodesPage {
        if tab == .topics {
            if let page = try? parse(data, at: url) {
                return NodesPage(nodes: [], posts: page.posts, next: page.next)
            }
            return NodesPage(nodes: [], posts: [], next: nil)
        }
        let nodes = parseNodeLinks(data, at: url)
        var nextURL: URL?
        NativeHTML.withXML(data) { _, text in
            let href = text("//div[@class='pagination']//a[normalize-space(.)='下一页']/@href", nil)
            if !href.isEmpty, let u = URL(string: href, relativeTo: url)?.absoluteURL, isInternal(u), u != url {
                nextURL = u
            }
        }
        return NodesPage(nodes: nodes, posts: [], next: nextURL)
    }

    private static func parseForumCounts(context: xmlXPathContextPtr, text: (String, xmlNodePtr?) -> String) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        guard let obj = xmlXPathEvalExpression("//a[starts-with(@href,'/forum/')]", context) else { return counts }
        defer { xmlXPathFreeObject(obj) }
        guard let nodes = obj.pointee.nodesetval?.pointee else { return counts }
        for i in 0..<Int(nodes.nodeNr) {
            let node = nodes.nodeTab[i]!
            let href = text("./@href", node)
            guard href.hasPrefix("/forum/"), let fid = Int(href.dropFirst(7)) else { continue }
            let raw = text(".", node)
            let tailDigits = raw.split(whereSeparator: { !$0.isNumber }).last.flatMap { Int($0) }
            if let tailDigits, tailDigits > (counts[fid] ?? 0) {
                counts[fid] = tailDigits
            }
        }
        return counts
    }

    private static func parseHotTopics(context: xmlXPathContextPtr, text: (String, xmlNodePtr?) -> String) -> [HotPeriod: [HotTopic]] {
        var out: [HotPeriod: [HotTopic]] = [:]
        for period in HotPeriod.allCases {
            guard let obj = xmlXPathEvalExpression("//div[@data-daily-hot-topics-panel='\(period.rawValue)']//li/a", context) else { continue }
            defer { xmlXPathFreeObject(obj) }
            guard let nodes = obj.pointee.nodesetval?.pointee, nodes.nodeNr > 0 else { continue }
            var list: [HotTopic] = []
            for i in 0..<Int(nodes.nodeNr) {
                let a = nodes.nodeTab[i]!
                let href = text("./@href", a)
                guard href.hasPrefix("/topic/"), let tid = Int(href.dropFirst(7)) else { continue }
                let title = text(".//span[contains(@class,'daily-hot-topics-title')]", a)
                let countText = text(".//span[contains(@class,'daily-hot-topics-count')]", a)
                if !title.isEmpty {
                    list.append(HotTopic(id: tid, title: title, countText: countText))
                }
            }
            if !list.isEmpty { out[period] = list }
        }
        return out
    }

    static func parseNodeLinks(_ data: Data, at url: URL) -> [NodeTag] {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { return [] }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { return [] }
        defer { xmlXPathFreeContext(context) }

        var seen = Set<Int>()
        var results: [NodeTag] = []

        if let rowObj = xmlXPathEvalExpression("//li[contains(concat(' ',@class,' '),' node-node-row ')]", context) {
            defer { xmlXPathFreeObject(rowObj) }
            if let rows = rowObj.pointee.nodesetval?.pointee, rows.nodeNr > 0 {
                for i in 0..<Int(rows.nodeNr) {
                    let row = rows.nodeTab[i]!
                    let saved = context.pointee.node
                    context.pointee.node = row
                    var href = ""
                    var name = ""
                    if let linkObj = xmlXPathEvalExpression(".//a[contains(concat(' ',@class,' '),' post-title ') and starts-with(@href,'/node/')]", context) {
                        if let links = linkObj.pointee.nodesetval?.pointee, links.nodeNr > 0, let a = links.nodeTab[0] {
                            href = attr(a, "href")
                            if let ptr = xmlNodeGetContent(a) {
                                name = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
                                xmlFree(ptr)
                            }
                        }
                        xmlXPathFreeObject(linkObj)
                    }
                    var count = ""
                    var updated = ""
                    if let metaObj = xmlXPathEvalExpression("string(.//div[contains(concat(' ',@class,' '),' post-meta ')])", context) {
                        defer { xmlXPathFreeObject(metaObj) }
                        if let val = metaObj.pointee.stringval {
                            let meta = String(cString: val)
                            if let range = meta.range(of: #"(\d+)\s*篇帖子"#, options: .regularExpression) {
                                count = String(meta[range]).filter(\.isNumber)
                            }
                            if let uRange = meta.range(of: #"更新于\s*(?:(?!创建于)[^\s·])+"#, options: .regularExpression) {
                                updated = String(meta[uRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                    }
                    func str(_ expr: String) -> String {
                        guard let obj = xmlXPathEvalExpression("string(\(expr))", context) else { return "" }
                        defer { xmlXPathFreeObject(obj) }
                        guard let v = obj.pointee.stringval else { return "" }
                        return String(cString: v).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    let author = str(".//div[contains(@class,'post-meta')]//a[1]")
                    let desc = str("normalize-space(.//div[contains(@class,'node-card-desc')])")
                    let tag = str(".//span[contains(@class,'node-tag')][1]")
                    let avatarRaw = str(".//img[contains(@class,'avatar-img')]/@src")
                    let avatar = avatarRaw.isEmpty ? nil : URL(string: avatarRaw, relativeTo: url)?.absoluteURL
                    context.pointee.node = saved
                    let cleaned = name.replacingOccurrences(of: "\n", with: " ").split(separator: " ").joined(separator: " ")
                    guard href.hasPrefix("/node/"), let id = Int(href.dropFirst(6)),
                          !cleaned.isEmpty, cleaned.count <= 32, seen.insert(id).inserted else { continue }
                    results.append(NodeTag(
                        id: id, name: cleaned, count: count,
                        desc: desc, author: author, updated: updated, tag: tag,
                        avatar: avatar?.scheme == "https" ? avatar : nil
                    ))
                }
                if !results.isEmpty { return results }
            }
        }

        guard let obj = xmlXPathEvalExpression("//a[starts-with(@href,'/node/')]", context) else { return [] }
        defer { xmlXPathFreeObject(obj) }
        guard let nodes = obj.pointee.nodesetval?.pointee else { return [] }

        for i in 0..<Int(nodes.nodeNr) {
            let node = nodes.nodeTab[i]!
            let href = attr(node, "href")
            guard href.hasPrefix("/node/"), let id = Int(href.dropFirst(6)) else { continue }
            let rawName: String
            if let content = xmlNodeGetContent(node) {
                rawName = String(cString: content).trimmingCharacters(in: .whitespacesAndNewlines)
                xmlFree(content)
            } else { continue }
            let cleaned = rawName.replacingOccurrences(of: "\n", with: " ").split(separator: " ").joined(separator: " ")
            guard !cleaned.isEmpty, cleaned.count <= 32, seen.insert(id).inserted else { continue }
            let titleAttr = attr(node, "title")
            let count = titleAttr.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? ""
            results.append(NodeTag(id: id, name: cleaned, count: count))
        }
        return results
    }

    static func parseTopic(_ data: Data, at url: URL, requestedPage: Int) throws -> TopicDetail {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { throw URLError(.cannotParseResponse) }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { throw URLError(.cannotParseResponse) }
        defer { xmlXPathFreeContext(context) }

        func stringValue(_ expr: String, on node: xmlNodePtr? = nil) -> String {
            let prev = context.pointee.node
            if let node { context.pointee.node = node }
            defer { if node != nil { context.pointee.node = prev } }
            guard let res = xmlXPathEvalExpression("string(\(expr))", context) else { return "" }
            defer { xmlXPathFreeObject(res) }
            guard let val = res.pointee.stringval else { return "" }
            return String(cString: val).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let topicID = url.pathComponents.last.flatMap { Int($0) } ?? (Int(url.lastPathComponent) ?? 0)
        let linkTitle = stringValue("//h1[contains(@class,'post-content-title')]/a[1]")
        let title = linkTitle.isEmpty ? stringValue("//h1[contains(@class,'post-content-title')]") : linkTitle
        guard !title.isEmpty else { throw URLError(.cannotParseResponse) }

        let views = stringValue("//div[@class='post-content-stats']/span[1]")
        let repliesStr = stringValue("//div[@class='post-content-stats']/span[2]")
        let repliesCount = Int(repliesStr.filter(\.isNumber)) ?? 0

        let forumHref = stringValue("//div[contains(@class,'breadcrumb') or contains(@class,'post-content-forum')]//a[starts-with(@href,'/forum/')][last()]/@href")
        let forumName = stringValue("//div[contains(@class,'breadcrumb') or contains(@class,'post-content-forum')]//a[starts-with(@href,'/forum/')][last()]")
        let forumID = forumHref.hasPrefix("/forum/") ? Int(forumHref.dropFirst(7)) : nil

        let firstEntryNode: xmlNodePtr? = {
            guard let obj = xmlXPathEvalExpression("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item')][1]", context) else { return nil }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee, set.nodeNr > 0 else { return nil }
            return set.nodeTab[0]
        }()

        let author = stringValue(".//a[contains(@class,'post-author')]", on: firstEntryNode)
        let authorUID = stringValue(".//span[contains(@class,'user-uid-badge')]", on: firstEntryNode)
        let authorTitle = stringValue(".//span[contains(@class,'gacha-title-name')]", on: firstEntryNode)
        let avatarSrc = stringValue(".//div[@class='post-avatar']//img/@src", on: firstEntryNode)
        let avatar = avatarSrc.isEmpty ? nil : URL(string: avatarSrc, relativeTo: url)?.absoluteURL
        let time = stringValue(".//span[contains(@class,'post-time')]", on: firstEntryNode)
        let editedNote = stringValue(".//div[contains(@class,'sb-limit-edit-time-note')]", on: firstEntryNode)
        let likesStr = stringValue(".//span[contains(@class,'donate-topic-reaction-count')]", on: firstEntryNode)
        let likes = Int(likesStr.filter(\.isNumber)) ?? 0

        var tags: [NodeTag] = []
        if let obj = xmlXPathEvalExpression("//div[@class='node-topic-tags']/a[starts-with(@href,'/node/')]", context) {
            defer { xmlXPathFreeObject(obj) }
            if let set = obj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let node = set.nodeTab[i]!
                    let href = stringValue("./@href", on: node)
                    let name = stringValue("./span", on: node)
                    if href.hasPrefix("/node/"), let id = Int(href.dropFirst(6)), !name.isEmpty {
                        tags.append(NodeTag(id: id, name: name, count: ""))
                    }
                }
            }
        }

        var blocks: [ContentBlock] = []
        if let bodyObj = xmlXPathEvalExpression("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item')][1]//div[contains(@class,'nb-editor-post-content')]", context) {
            defer { xmlXPathFreeObject(bodyObj) }
            if let set = bodyObj.pointee.nodesetval?.pointee, set.nodeNr > 0 {
                blocks = extractBlocks(from: set.nodeTab[0]!, baseURL: url)
            }
        }
        if blocks.isEmpty,
           let bodyObj = xmlXPathEvalExpression("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item')][1]//div[contains(@class,'post-readability-content') or contains(@class,'post-content')]", context) {
            defer { xmlXPathFreeObject(bodyObj) }
            if let set = bodyObj.pointee.nodesetval?.pointee, set.nodeNr > 0 {
                blocks = extractBlocks(from: set.nodeTab[0]!, baseURL: url)
            }
        }

        let loginGateCount = stringValue("//section[@data-replies-login-visible='1' or contains(@class,'replies-login-visible')]//strong[contains(@class,'replies-login-visible-count')]")
        let loginRequired = !loginGateCount.isEmpty

        var replies: [TopicReply] = []
        if let replyObj = xmlXPathEvalExpression("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item') and position()>1]", context) {
            defer { xmlXPathFreeObject(replyObj) }
            if let set = replyObj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let li = set.nodeTab[i]!
                    let rIDAttr = stringValue("./@id", on: li)
                    let rID = Int(rIDAttr.filter(\.isNumber)) ?? ((requestedPage - 1) * 50 + i + 1)
                    let dataFloor = Int(stringValue("./@data-floor", on: li))
                    let anchorFloor = Int(stringValue(".//a[contains(@class,'post-floor')]", on: li).filter(\.isNumber))
                    let floor = dataFloor ?? anchorFloor ?? ((requestedPage - 1) * 50 + i + 1)
                    let parentFloor = Int(stringValue("./@data-quote-threads-parent-floor", on: li))
                    let replyRef = stringValue(".//span[contains(@class,'quote-threads-reference')]", on: li)
                    let primaryAuthor = stringValue(".//a[contains(@class,'post-author')]", on: li)
                    let rAuthor = primaryAuthor.isEmpty
                        ? stringValue(".//a[starts-with(@href,'/user/') and normalize-space(.)!=''][1]", on: li)
                        : primaryAuthor
                    let rAvatarSrc = stringValue(".//div[@class='post-avatar']//img/@src", on: li)
                    let rAvatar = rAvatarSrc.isEmpty ? nil : URL(string: rAvatarSrc, relativeTo: url)?.absoluteURL
                    let isOP = !stringValue(".//span[contains(@class,'topic-op-badge')]", on: li).isEmpty || (!author.isEmpty && rAuthor == author)
                    let rTime = stringValue(".//span[contains(@class,'post-time')]", on: li)
                    let donateLikes = stringValue(".//span[contains(@class,'donate-reaction-count')]", on: li)
                    let fallbackLikes = donateLikes.isEmpty
                        ? stringValue(".//span[contains(@class,'like-count') or contains(@class,'reaction-count')]", on: li)
                        : donateLikes
                    let rLikes = Int(fallbackLikes.filter(\.isNumber)) ?? 0
                    var reward: TopicReply.Reward?
                    if let badge = NativeHTML.nodes(".//div[contains(concat(' ', normalize-space(@class), ' '), ' post-ops ')]/span[contains(@class,'red-packet-reply-reward')]", in: context, on: li).first,
                       let points = Int(stringValue("./span[contains(@class,'red-packet-reply-points')]", on: badge)), points > 0 {
                        let label = attr(badge, "aria-label")
                        let detail = label.isEmpty ? stringValue("./span[contains(@class,'red-packet-reply-tooltip')]", on: badge) : label
                        reward = TopicReply.Reward(points: points, detail: detail)
                    }
                    var rBlocks: [ContentBlock] = []
                    let saved = context.pointee.node
                    context.pointee.node = li
                    if let cObj = xmlXPathEvalExpression(".//div[contains(@class,'nb-editor-post-content')]", context) {
                        if let cSet = cObj.pointee.nodesetval?.pointee, cSet.nodeNr > 0 {
                            rBlocks = extractBlocks(from: cSet.nodeTab[0]!, baseURL: url)
                        }
                        xmlXPathFreeObject(cObj)
                    }
                    if rBlocks.isEmpty,
                       let cObj = xmlXPathEvalExpression(".//div[contains(@class,'post-readability-content') or contains(@class,'post-content')]", context) {
                        if let cSet = cObj.pointee.nodesetval?.pointee, cSet.nodeNr > 0 {
                            rBlocks = extractBlocks(from: cSet.nodeTab[0]!, baseURL: url)
                        }
                        xmlXPathFreeObject(cObj)
                    }
                    context.pointee.node = li
                    var rEditURL: URL?
                    let rEditHref = stringValue(".//a[starts-with(@href,'/reply_edit/')][1]/@href", on: li)
                    if !rEditHref.isEmpty, let u = URL(string: rEditHref, relativeTo: url)?.absoluteURL, isInternal(u) {
                        rEditURL = u
                    }
                    let targetID = rEditURL.flatMap { Int($0.lastPathComponent) } ?? Int(rIDAttr.filter(\.isNumber))
                    let rDeleteForm = targetID.flatMap { parseDeleteForm(in: context, on: li, isTopic: false, topicID: topicID, targetID: $0) }
                    let rLikeAction = parseReplyLike(in: context, on: li)
                    context.pointee.node = saved
                    if !rAuthor.isEmpty || !rBlocks.isEmpty {
                        replies.append(TopicReply(
                            id: rID,
                            floor: floor,
                            parentFloor: parentFloor,
                            replyRef: replyRef,
                            author: rAuthor.isEmpty ? "匿名饼友" : rAuthor,
                            avatar: rAvatar?.scheme == "https" ? rAvatar : nil,
                            isOP: isOP,
                            time: rTime,
                            blocks: rBlocks,
                            likes: rLikes,
                            reward: reward,
                            editURL: rEditURL,
                            deleteForm: rDeleteForm,
                            likeAction: rLikeAction
                        ))
                    }
                }
            }
        }

        var recommendedNodes: [NodeTag] = []
        if let recObj = xmlXPathEvalExpression("//div[@class='node-popular-list']/a[starts-with(@href,'/node/')]", context) {
            defer { xmlXPathFreeObject(recObj) }
            if let set = recObj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let a = set.nodeTab[i]!
                    let href = stringValue("./@href", on: a)
                    let name = stringValue(".//span[@class='node-popular-name']", on: a)
                    let count = stringValue(".//span[@class='node-popular-count']", on: a)
                    if href.hasPrefix("/node/"), let id = Int(href.dropFirst(6)), !name.isEmpty {
                        recommendedNodes.append(NodeTag(id: id, name: name, count: count))
                    }
                }
            }
        }

        let nextHref = stringValue("//div[@class='pagination']//a[normalize-space(.)='下一页']/@href")
        let nextPage = nextHref.isEmpty ? nil : URL(string: nextHref, relativeTo: url)?.absoluteURL
        var totalPages = requestedPage
        if let pageObj = xmlXPathEvalExpression("//div[@class='pagination']//a", context) {
            defer { xmlXPathFreeObject(pageObj) }
            if let set = pageObj.pointee.nodesetval?.pointee {
                for i in 0..<Int(set.nodeNr) {
                    let txt = stringValue(".", on: set.nodeTab[i])
                    if let n = Int(txt), n > totalPages { totalPages = n }
                }
            }
        }

        var topicEditURL: URL?
        let tEditHref = stringValue("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item')][1]//a[starts-with(@href,'/topic_edit/')][1]/@href")
        if !tEditHref.isEmpty, let u = URL(string: tEditHref, relativeTo: url)?.absoluteURL, isInternal(u) {
            topicEditURL = u
        }
        var topicDeleteForm: DeleteActionForm?
        if let firstObj = xmlXPathEvalExpression("//ul[contains(@class,'topic-post-list')]/li[contains(@class,'post-item')][1]", context) {
            defer { xmlXPathFreeObject(firstObj) }
            if let set = firstObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let firstLI = set.nodeTab[0] {
                topicDeleteForm = parseDeleteForm(in: context, on: firstLI, isTopic: true, topicID: topicID, targetID: topicID)
            }
        }

        return TopicDetail(
            id: topicID,
            title: title,
            forum: forumName,
            forumID: forumID,
            author: author,
            authorUID: authorUID,
            authorTitle: authorTitle,
            avatar: avatar?.scheme == "https" ? avatar : nil,
            time: time,
            editedNote: editedNote,
            views: views,
            repliesCount: max(repliesCount, Int(loginGateCount) ?? 0, replies.count),
            likes: likes,
            tags: tags,
            blocks: blocks,
            replies: replies,
            repliesLoginRequired: loginRequired && replies.isEmpty,
            recommendedNodes: recommendedNodes,
            currentPage: requestedPage,
            totalPages: max(1, totalPages),
            nextPage: nextPage.flatMap { isInternal($0) ? $0 : nil },
            editURL: topicEditURL,
            deleteForm: topicDeleteForm,
            activities: firstEntryNode.map { TopicActivity.parse(in: context, post: $0, topicID: topicID, text: stringValue) } ?? []
        )
    }

    private static func parseDeleteForm(in context: xmlXPathContextPtr, on node: xmlNodePtr, isTopic: Bool, topicID: Int, targetID: Int) -> DeleteActionForm? {
        let forms = NativeHTML.nodes(".//form[@action='/sb_limit_edit_time_delete']", in: context, on: node)
        guard let form = forms.first else { return nil }
        var fields: [String: String] = [:]
        for input in NativeHTML.nodes(".//input[@type='hidden' and @name]", in: context, on: form) {
            let name = attr(input, "name")
            if !name.isEmpty { fields[name] = attr(input, "value") }
        }
        guard let csrf = fields["_csrf"], !csrf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let opKey = fields["operation_key"], !opKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let type = fields["content_type"], type == (isTopic ? "topic" : "reply"),
              let rawCost = fields["quoted_cost"], let cost = Int(rawCost), cost >= 0, rawCost == String(cost),
              fields["topic_id"] == String(topicID),
              fields["content_id"] == String(targetID) else { return nil }
        var confirm = attr(form, "data-confirm")
        if confirm.isEmpty, let btn = NativeHTML.nodes(".//button", in: context, on: form).first {
            confirm = attr(btn, "data-confirm")
        }
        let result = DeleteActionForm(fields: fields, confirmMessage: confirm, quotedCost: cost, isTopic: isTopic, targetID: targetID)
        return result.isValid(topicID: topicID, targetID: targetID) ? result : nil
    }

    private static func parseReplyLike(in context: xmlXPathContextPtr, on node: xmlNodePtr) -> ReplyLikeAction? {
        let forms = NativeHTML.nodes(".//form[@action='/donate_reply_reaction']", in: context, on: node)
        guard let form = forms.first else { return nil }
        var csrf = ""
        var replyID = 0
        for input in NativeHTML.nodes(".//input[@type='hidden' and @name]", in: context, on: form) {
            let name = attr(input, "name")
            let val = attr(input, "value")
            if name == "_csrf" { csrf = val }
            else if name == "donate_reaction_reply_id" { replyID = Int(val) ?? 0 }
        }
        guard !csrf.isEmpty, replyID > 0 else { return nil }
        var liked = false
        var tiers: [Int] = []
        if let btn = NativeHTML.nodes(".//button[@data-donate-reaction or contains(@class,'donate-reaction-action')]", in: context, on: form).first {
            liked = attr(btn, "data-liked") == "1"
            tiers = attr(btn, "data-tiers").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        return ReplyLikeAction(replyID: replyID, csrf: csrf, liked: liked, tiers: tiers)
    }

    private static func tagName(_ node: xmlNodePtr) -> String {
        guard let name = node.pointee.name else { return "" }
        return String(cString: name).lowercased()
    }

    private static func attr(_ node: xmlNodePtr, _ key: String) -> String {
        guard let ptr = xmlGetProp(node, key) else { return "" }
        defer { xmlFree(ptr) }
        return String(cString: ptr)
    }

    private static func extractBlocks(from root: xmlNodePtr, baseURL: URL) -> [ContentBlock] {
        var blocks: [ContentBlock] = []
        var inlineBuffer = AttributedString()

        func flushInline() {
            let trimmed = String(inlineBuffer.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                blocks.append(.paragraph(trimAttributed(inlineBuffer)))
            }
            inlineBuffer = AttributedString()
        }

        func appendInline(_ node: xmlNodePtr, container: inout AttributedString, isBold: Bool = false) {
            if node.pointee.type == XML_TEXT_NODE || node.pointee.type == XML_CDATA_SECTION_NODE {
                if let ptr = node.pointee.content {
                    let s = String(cString: ptr)
                    if !s.isEmpty {
                        var piece = AttributedString(s)
                        if isBold { piece.inlinePresentationIntent = .stronglyEmphasized }
                        container.append(piece)
                    }
                }
                return
            }
            guard node.pointee.type == XML_ELEMENT_NODE else { return }
            let tag = tagName(node)
            if ["script", "style", "svg", "noscript", "button"].contains(tag) { return }
            let cls = attr(node, "class")
            if cls.contains("node-topic-tags") || cls.contains("sb-limit-edit-time-note") || cls.contains("donate") { return }

            switch tag {
            case "br":
                container.append(AttributedString("\n"))
            case "img":
                let src = attr(node, "src").isEmpty ? attr(node, "data-cdn-rewrite-origin-src") : attr(node, "src")
                if let resolved = URL(string: src, relativeTo: baseURL)?.absoluteURL,
                   ["http", "https"].contains(resolved.scheme?.lowercased() ?? "") {
                    let alt = attr(node, "alt")
                    if !String(container.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(.paragraph(trimAttributed(container)))
                        container = AttributedString()
                    }
                    blocks.append(.image(resolved, alt))
                }
            case "a":
                let href = attr(node, "href")
                let linkURL = unwrapRedirect(href, relativeTo: baseURL)
                var sub = AttributedString()
                var child = node.pointee.children
                while let c = child {
                    appendInline(c, container: &sub, isBold: isBold)
                    child = c.pointee.next
                }
                if let linkURL, !String(sub.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    sub.link = linkURL
                }
                container.append(sub)
            case "strong", "b":
                var child = node.pointee.children
                while let c = child {
                    appendInline(c, container: &container, isBold: true)
                    child = c.pointee.next
                }
            case "code":
                if let ptr = xmlNodeGetContent(node) {
                    var piece = AttributedString(String(cString: ptr))
                    xmlFree(ptr)
                    piece.inlinePresentationIntent = .code
                    container.append(piece)
                }
            default:
                var child = node.pointee.children
                while let c = child {
                    appendInline(c, container: &container, isBold: isBold)
                    child = c.pointee.next
                }
            }
        }

        func walk(_ node: xmlNodePtr) {
            var child = node.pointee.children
            while let c = child {
                defer { child = c.pointee.next }
                if c.pointee.type == XML_TEXT_NODE {
                    appendInline(c, container: &inlineBuffer)
                    continue
                }
                guard c.pointee.type == XML_ELEMENT_NODE else { continue }
                let tag = tagName(c)
                if ["script", "style", "svg", "noscript"].contains(tag) { continue }
                let cls = attr(c, "class")
                if cls.contains("node-topic-tags") || cls.contains("sb-limit-edit-time-note") || cls.contains("donate") { continue }

                switch tag {
                case "h1", "h2", "h3", "h4":
                    flushInline()
                    if let ptr = xmlNodeGetContent(c) {
                        let txt = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
                        xmlFree(ptr)
                        if !txt.isEmpty { blocks.append(.heading(Int(tag.dropFirst()) ?? 2, txt)) }
                    }
                case "pre":
                    flushInline()
                    if let ptr = xmlNodeGetContent(c) {
                        let code = String(cString: ptr).trimmingCharacters(in: .newlines)
                        xmlFree(ptr)
                        if !code.isEmpty { blocks.append(.code(code)) }
                    }
                case "blockquote":
                    flushInline()
                    var q = AttributedString()
                    var qChild = c.pointee.children
                    while let qc = qChild {
                        appendInline(qc, container: &q)
                        qChild = qc.pointee.next
                    }
                    let txt = String(q.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !txt.isEmpty { blocks.append(.quote(trimAttributed(q))) }
                case "p":
                    flushInline()
                    var p = AttributedString()
                    var pChild = c.pointee.children
                    while let pc = pChild {
                        appendInline(pc, container: &p)
                        pChild = pc.pointee.next
                    }
                    let txt = String(p.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !txt.isEmpty { blocks.append(.paragraph(trimAttributed(p))) }
                case "ul", "ol":
                    flushInline()
                    var li = c.pointee.children
                    var idx = 1
                    while let item = li {
                        if item.pointee.type == XML_ELEMENT_NODE && tagName(item) == "li" {
                            var row = AttributedString(tag == "ol" ? "\(idx). " : "• ")
                            idx += 1
                            var sub = item.pointee.children
                            while let s = sub {
                                appendInline(s, container: &row)
                                sub = s.pointee.next
                            }
                            if !String(row.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                blocks.append(.paragraph(trimAttributed(row)))
                            }
                        }
                        li = item.pointee.next
                    }
                case "img":
                    flushInline()
                    let src = attr(c, "src").isEmpty ? attr(c, "data-cdn-rewrite-origin-src") : attr(c, "src")
                    if let resolved = URL(string: src, relativeTo: baseURL)?.absoluteURL,
                       ["http", "https"].contains(resolved.scheme?.lowercased() ?? "") {
                        blocks.append(.image(resolved, attr(c, "alt")))
                    }
                case "div", "section", "article":
                    flushInline()
                    walk(c)
                default:
                    appendInline(c, container: &inlineBuffer)
                }
            }
            flushInline()
        }

        walk(root)
        return blocks
    }

    private static func trimAttributed(_ input: AttributedString) -> AttributedString {
        var result = input
        while let first = result.characters.first, first.isWhitespace || first.isNewline {
            result.removeSubrange(result.startIndex..<result.index(afterCharacter: result.startIndex))
        }
        while let last = result.characters.last, last.isWhitespace || last.isNewline {
            result.removeSubrange(result.index(beforeCharacter: result.endIndex)..<result.endIndex)
        }
        return result
    }
}
