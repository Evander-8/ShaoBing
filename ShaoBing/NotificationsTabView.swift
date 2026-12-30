import SwiftUI

enum NotificationCategory: String, CaseIterable, Identifiable {
    case all
    case direct
    case interaction
    case likes
    case reward
    case title
    case system
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .direct: "私信"
        case .interaction: "回复与提及"
        case .likes: "点赞"
        case .reward: "积分与打赏"
        case .title: "称号"
        case .system: "系统"
        case .other: "其他"
        }
    }

    var icon: String {
        switch self {
        case .all: "bell"
        case .direct: "envelope"
        case .interaction: "bubble.left.and.text.bubble.right"
        case .likes: "heart"
        case .reward: "sparkles"
        case .title: "medal"
        case .system: "megaphone"
        case .other: "ellipsis.circle"
        }
    }

    var tint: Color {
        switch self {
        case .all: .biscuit
        case .direct: .teal
        case .interaction: .blue
        case .likes: .pink
        case .reward: .orange
        case .title: .purple
        case .system: .indigo
        case .other: .secondary
        }
    }

    static func classify(_ record: AccountRecord) -> NotificationCategory {
        let badge = record.badge
        let title = record.title
        let body = record.subtitle
        let combined = "\(badge) \(title) \(body)"
        if badge.contains("私信") || record.url?.path.hasPrefix("/direct_messages") == true {
            return .direct
        }
        if body.contains("被点赞") || body.contains("点赞了") || body.contains("获赞") || badge.contains("赞") {
            return .likes
        }
        if badge.contains("提及") || badge.contains("回复") || badge.contains("评论") ||
            body.contains("回复了") || body.contains("提及了") ||
            (body.contains("回帖") && !body.contains("获得") && !body.contains("积分")) {
            return .interaction
        }
        if combined.contains("称号") || combined.contains("熔炼") || combined.contains("回收") {
            return .title
        }
        if combined.contains("积分") || combined.contains("打赏") || combined.contains("奖励") ||
            combined.contains("红包") || combined.contains("悬赏") || combined.contains("虚拟卡") ||
            combined.contains("烧饼") || combined.contains("聚宝盆") ||
            combined.contains("抽奖") || combined.contains("开奖") || combined.contains("发奖") ||
            combined.contains("奖品") || combined.contains("中奖") || combined.contains("兑现") {
            return .reward
        }
        if badge.contains("系统") || title.contains("系统") || combined.contains("社区治理") ||
            combined.contains("节点") || combined.contains("审核") || combined.contains("公告") ||
            combined.contains("置顶") || combined.contains("认证") {
            return .system
        }
        return .other
    }
}

struct NotificationsTabView: View {
    @Environment(Reader.self) private var reader

    var body: some View {
        NotificationsInbox().id(reader.account.userID)
    }
}

private struct NotificationLink: Hashable {
    let target: NotificationTarget
    let title: String
}

private struct NotificationsInbox: View {
    @Environment(Reader.self) private var reader
    @Environment(NotificationMonitor.self) private var monitor
    @Environment(\.infoDensity) private var density
    @Environment(\.conservePower) private var conservePower

    @State private var path = NavigationPath()
    @State private var category: NotificationCategory = .all
    @State private var cache = NotificationInboxCache()
    @State private var requestID: UUID?
    @State private var loadedRevision: Int?
    @State private var failed = false
    @State private var openRevision = 0

    private var visibleCategories: [NotificationCategory] {
        NotificationCategory.allCases.filter { $0 != .other || !cache.entries(for: .other).isEmpty }
    }

    private var loading: Bool { requestID != nil }
    private var loaded: Bool { cache.userID != nil }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let userID = reader.account.userID {
                    contentView(userID: userID)
                } else if reader.checkingAccount {
                    ProgressView("正在同步账号…")
                } else {
                    ContentUnavailableView {
                        Label("请先登录", systemImage: "bell")
                    } description: {
                        Text("登录后即可查看私信、回复、提及、点赞、积分和系统通知。")
                    } actions: {
                        Button("去登录") { reader.openWeb("/login") }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle("通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ReaderSettings()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("通知设置")
                }
            }
            .navigationDestination(for: Route.self) { route in
                RouteDestination(route: route)
            }
            .navigationDestination(for: NotificationLink.self) { link in
                if let userID = reader.account.userID {
                    destination(link, userID: userID)
                }
            }
            .tint(.biscuit)
        }
        .onChange(of: monitor.openNotificationsRequested, initial: true) { _, requested in
            guard requested, let userID = reader.account.userID else { return }
            category = .all
            var newPath = NavigationPath()
            if let target = monitor.consumeTarget(userID: userID) {
                newPath.append(NotificationLink(target: target, title: ""))
            }
            path = newPath
            loadedRevision = nil
            openRevision += 1
        }
        .task(id: "\(monitor.inboxRevision)-\(openRevision)-\(category == .direct)-\(path.isEmpty)") {
            guard let userID = reader.account.userID, category != .direct else { return }
            let requested = openRevision > 0 && loadedRevision == nil
            guard requested || path.isEmpty else { return }
            if requested || !loaded || (!conservePower && loadedRevision != monitor.inboxRevision) {
                await load(userID: userID, reset: true)
            }
        }
    }

    private func contentView(userID: Int) -> some View {
        let entries = cache.entries(for: category)
        return VStack(spacing: 0) {
            categoryBar
            Divider().overlay(Color.hairline)

            if category == .direct {
                DirectMessagesView(embedded: true)
            } else {
                List {
                    if failed {
                        Button("通知加载失败，点击重试") {
                            Task { await load(userID: userID, reset: true) }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    } else if entries.isEmpty && loaded {
                        ContentUnavailableView(
                            cache.next != nil ? "当前页没有「\(category.title)」通知" : (category == .all ? "暂无通知" : "暂无「\(category.title)」通知"),
                            systemImage: category.icon
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    ForEach(entries) { entry in
                        notificationRowLink(entry)
                            .listRowInsets(EdgeInsets(top: density.accountVerticalPadding + 2, leading: 16, bottom: density.accountVerticalPadding + 2, trailing: 16))
                            .listRowBackground(Color.surface)
                            .listRowSeparatorTint(Color.hairline)
                    }
                    if let next = cache.next {
                        Button {
                            Task { await load(userID: userID, reset: false, nextURL: next) }
                        } label: {
                            HStack {
                                Spacer()
                                if loading {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("加载更多")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Color.biscuit)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .disabled(loading)
                        .listRowBackground(Color.surface)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await load(userID: userID, reset: true)
                }
                .overlay {
                    if loading && !loaded {
                        ProgressView("正在加载通知…")
                    }
                }
            }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleCategories) { cat in
                    let selected = category == cat
                    let num = cache.entries(for: cat).count
                    Button {
                        category = cat
                    } label: {
                        HStack(spacing: 4) {
                            Text(cat.title)
                                .font(.caption.weight(selected ? .semibold : .medium))
                            if num > 0 && cat != .all && cat != .direct {
                                Text("\(num)")
                                    .font(.caption2.monospacedDigit())
                                    .opacity(selected ? 0.9 : 0.65)
                            }
                        }
                        .foregroundStyle(selected ? .white : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(selected ? Color.biscuit : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(Color.surface)
    }

    @ViewBuilder private func notificationRowLink(_ entry: NotificationInboxCache.Entry) -> some View {
        if let target = entry.target {
            let title = entry.category == .direct ? entry.record.title : entry.record.subtitle
            NavigationLink(value: NotificationLink(target: target, title: title)) {
                rowContent(entry.record, cat: entry.category)
            }
        } else {
            rowContent(entry.record, cat: entry.category)
        }
    }

    @ViewBuilder private func destination(_ link: NotificationLink, userID: Int) -> some View {
        switch link.target {
        case .direct(let id):
            DirectMessageChatView(threadURL: Community.url("/direct_messages/\(id)"), initialName: link.title.isEmpty ? "私信" : link.title)
        case .topic(let id, let floor):
            let post = Post(id: id, title: link.title.isEmpty ? "话题" : link.title, author: "", forum: "")
            TopicDetailView(post: post, initialFloor: floor)
        case .reply(let topic, let id, let page):
            NotificationReplyView(topicID: topic, replyID: id, page: page, title: link.title)
        case .points:
            PointsCenterView(userID: userID)
        case .titles(let tab):
            GachaHubView(initialTab: tab)
        }
    }

    private func rowContent(_ record: AccountRecord, cat: NotificationCategory) -> some View {
        return HStack(alignment: .top, spacing: 12) {
            if let avatar = record.avatar {
                Avatar(url: avatar, name: record.title, tint: cat.tint, size: 38)
            } else {
                Image(systemName: cat.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cat.tint)
                    .frame(width: 38, height: 38)
                    .background(cat.tint.opacity(0.12), in: Circle())
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !record.badge.isEmpty && record.badge != record.title {
                        StatusChip(text: record.badge, color: cat.tint)
                    }
                    Spacer(minLength: 4)
                    if !record.value.isEmpty {
                        Text(record.value)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                if !record.subtitle.isEmpty {
                    Text(record.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @MainActor private func load(userID: Int, reset: Bool, nextURL: URL? = nil) async {
        guard reader.account.userID == userID, reset || (!loading && nextURL == cache.next) else { return }
        let revision = reader.accountRevision
        let token = UUID()
        let target = nextURL ?? Community.url(AccountListKind.notifications.path(userID))
        requestID = token
        failed = false
        defer { if requestID == token { requestID = nil } }
        do {
            let page = try await Community.load(target, accountList: .notifications, userID: userID)
            try Task.checkCancellation()
            guard requestID == token, reader.account.userID == userID, reader.accountRevision == revision else { return }
            guard page.account.userID == userID else {
                if page.account == .guest { reader.acceptAccount(.guest) }
                failed = true
                return
            }
            reader.acceptAccount(page.account)
            if reset { cache = NotificationInboxCache() }
            cache.append(page.records, next: page.next, userID: userID)
            if reset {
                if category == .other && cache.entries(for: .other).isEmpty { category = .all }
                loadedRevision = monitor.inboxRevision
                await monitor.markViewedInApp(expectedUserID: userID)
            }
        } catch {
            if requestID == token && !Task.isCancelled { failed = true }
        }
    }
}

private struct NotificationReplyView: View {
    let topicID: Int
    let replyID: Int
    let page: Int
    let title: String
    @State private var resolved = false
    @State private var floor: Int?
    @State private var hintPage: Int?

    var body: some View {
        if resolved {
            let post = Post(id: topicID, title: title.isEmpty ? "话题" : title, author: "", forum: "", pageCount: hintPage ?? page)
            TopicDetailView(post: post, initialFloor: floor)
        } else {
            ProgressView("正在定位回复…")
                .task {
                    let url = Community.url("/topic/\(topicID)?p=\(page)&replyid=\(replyID)")
                    if let (data, location) = try? await Community.loadHTML(url), location.path == url.path {
                        if let value = NotificationTarget.replyFloor(in: data, replyID: replyID) {
                            floor = value
                        }
                        if let comps = URLComponents(url: location, resolvingAgainstBaseURL: false),
                           let p = comps.queryItems?.first(where: { $0.name == "p" })?.value.flatMap(Int.init),
                           p > 0 {
                            hintPage = p
                        }
                    }
                    if !Task.isCancelled {
                        resolved = true
                    }
                }
        }
    }
}
