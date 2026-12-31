import SwiftUI

struct FeedView: View {
    let path: String
    var showFilterBar = true
    @Environment(Reader.self) private var reader

    var body: some View {
        FeedContent(path: path, showFilterBar: showFilterBar)
            .id(reader.accountRevision)
    }
}

private struct FeedContent: View {
    let path: String
    let showFilterBar: Bool
    @Environment(Reader.self) private var reader
    @Environment(Library.self) private var library
    @AppStorage("hidePromotions") private var hidePromotions = false
    @AppStorage("hidePins") private var hidePins = false
    @Environment(\.infoDensity) private var density
    @Environment(\.conservePower) private var conservePower
    @Environment(\.scenePhase) private var phase

    @State private var rows = FeedRows()
    @State private var next: URL?
    @State private var loading = false
    @State private var hasLoaded = false
    @State private var checkingNew = false
    @State private var newTopicCount = 0
    @State private var failedURL: URL?
    @State private var requested: URL?
    @State private var statusFilter: StatusFilter = .all
    @State private var sortOrder: FeedSortOrder = .latest
    @State private var lastLoadedAt: ContinuousClock.Instant?

    var body: some View {
        let baseURL = Community.url(path)
        let pins = hidePins ? [] : rows.visiblePins(status: statusFilter, mutedKeywords: library.mutedKeywords)
        let items = rows.filtered(
            hidePromotions: hidePromotions,
            status: statusFilter,
            sort: sortOrder,
            mutedKeywords: library.mutedKeywords
        )

        VStack(spacing: 0) {
            if showFilterBar {
                filterBar
                Divider().overlay(Color.hairline)
            }
            List {
                if let failedURL, failedURL == baseURL {
                    retryRow(failedURL)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.surface)
                }

                if newTopicCount > 0 {
                    HStack {
                        Spacer()
                        Button {
                            newTopicCount = 0
                            requested = baseURL
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.caption.weight(.semibold))
                                Text("查看 \(newTopicCount) 个新增或更新话题")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.pillTrack, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.surface)
                }

                ForEach(pins) { post in
                    PostRow(post: post)
                        .listRowInsets(EdgeInsets(top: density.pinVerticalInset, leading: 16, bottom: density.pinVerticalInset, trailing: 16))
                        .listRowSeparatorTint(Color.hairline)
                        .listRowBackground(Color.surface)
                }

                ForEach(items) { post in
                    PostRow(post: post)
                        .listRowInsets(EdgeInsets(top: density.rowVerticalInset, leading: 16, bottom: density.rowVerticalInset, trailing: 16))
                        .listRowSeparatorTint(Color.hairline)
                        .listRowBackground(Color.surface)
                }

                if let failedURL, failedURL != baseURL {
                    retryRow(failedURL)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.surface)
                } else if let next, failedURL == nil {
                    Group {
                        if conservePower || items.isEmpty {
                            Button {
                                requested = next
                            } label: {
                                Text(loading ? "正在加载…" : "加载下一页")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.biscuit)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.plain)
                            .disabled(loading)
                        } else if phase == .active {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .task(id: next) { await load(next) }
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.surface)
                } else if hasLoaded && !rows.isEmpty && !loading && failedURL == nil {
                    Text(items.isEmpty && pins.isEmpty ? "当前筛选下没有帖子" : "已加载全部内容")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.surface)
        }
        .overlay {
            if !hasLoaded && failedURL == nil {
                ProgressView("正在加载话题…")
            } else if hasLoaded && rows.isEmpty && failedURL == nil {
                ContentUnavailableView {
                    Label("暂无话题", systemImage: "text.bubble")
                } description: {
                    Text("当前页面没有可显示的话题列表")
                } actions: {
                    HStack(spacing: 12) {
                        Button("重新加载") { requested = baseURL }
                            .buttonStyle(.borderedProminent)
                        Button("查看网页版") { reader.openWeb(baseURL) }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
        .task(id: phase == .active) {
            if phase == .active {
                if !hasLoaded && failedURL == nil {
                    await load(baseURL)
                } else if hasLoaded, !rows.isEmpty, let lastLoadedAt, lastLoadedAt.duration(to: .now) > .seconds(90), !conservePower, !checkingNew {
                    checkingNew = true
                    self.lastLoadedAt = .now
                    let known = Set(rows.items.map(\.id))
                    let replyCounts = Dictionary(uniqueKeysWithValues: rows.items.map { ($0.id, $0.replyCount) })
                    let delta = await FeedCache.shared.checkForNewCount(at: baseURL, knownIDs: known, knownReplyCounts: replyCounts)
                    if delta > 0 { newTopicCount = delta }
                    checkingNew = false
                }
            }
        }
        .task(id: requested) {
            if let requested {
                await load(requested, refresh: true)
                self.requested = nil
            }
        }
        .refreshable {
            newTopicCount = 0
            await load(baseURL, refresh: true)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 14) {
            if path == "/" || path.hasPrefix("/index.php") || path == "/hot_discussions" || path == "/topic_featured" {
                Menu {
                    ForEach(Forum.all) { forum in
                        NavigationLink(value: Route.forum(forum)) {
                            Label(forum.title, systemImage: forum.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("全部分类")
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .tint(.secondary)
            }

            Menu {
                ForEach(StatusFilter.allCases) { item in
                    Button {
                        statusFilter = item
                    } label: {
                        if statusFilter == item {
                            Label(item.rawValue, systemImage: "checkmark")
                        } else {
                            Text(item.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(statusFilter == .all ? "全部标签" : statusFilter.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(statusFilter == .all ? Color.secondary : Color.biscuit)
            }
            .tint(statusFilter == .all ? .secondary : .biscuit)

            Spacer(minLength: 8)

            Menu {
                Section("仅对已加载列表排序") {
                    ForEach(FeedSortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            if sortOrder == order {
                                Label(order.rawValue, systemImage: "checkmark")
                            } else {
                                Text(order.rawValue)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(sortOrder.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(sortOrder == .latest ? Color.secondary : Color.biscuit)
            }
            .tint(sortOrder == .latest ? .secondary : .biscuit)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.surface)
    }

    private func retryRow(_ url: URL) -> some View {
        VStack(spacing: 14) {
            Text("暂时无法加载帖子").font(.headline)
            HStack(spacing: 12) {
                Button("重试") { requested = url }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading)
                Button("查看网页版") { reader.openWeb(url) }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    @MainActor private func load(_ url: URL, refresh: Bool = false) async {
        guard !loading, !Task.isCancelled else { return }
        let revision = reader.accountRevision
        loading = true
        defer { loading = false }
        do {
            let first = url == Community.url(path)
            let page: Page
            if first {
                page = try await FeedCache.shared.page(url, refresh: refresh)
            } else {
                page = try await Community.load(url)
            }
            try Task.checkCancellation()
            guard revision == reader.accountRevision else { return }
            if first {
                reader.acceptAccount(page.account)
                rows = FeedRows()
                lastLoadedAt = .now
                newTopicCount = 0
                hasLoaded = true
            }
            rows.append(page.posts)
            next = page.next
            failedURL = nil
        } catch {
            if !Task.isCancelled { failedURL = url }
        }
    }
}

struct PostRow: View {
    let post: Post
    var archived = false
    @Environment(Library.self) private var library
    @Environment(Reader.self) private var reader
    @Environment(\.infoDensity) private var density

    private var forumInfo: Forum? {
        if let fid = post.forumID, let match = Forum.all.first(where: { $0.id == fid }) {
            return match
        }
        return Forum.all.first { $0.title == post.forum }
    }

    private var tint: Color { forumInfo?.color ?? .secondary }
    private var icon: String { forumInfo?.icon ?? "bubble.left.fill" }
    private var isRead: Bool { !archived && library.isRead(post.id) }
    private var titleFont: Font {
        switch density {
        case .compact: .subheadline.weight(.medium)
        case .standard: .callout.weight(.medium)
        case .comfortable: .body.weight(.medium)
        }
    }

    var body: some View {
        ZStack {
            NavigationLink(value: Route.topic(post)) {
                EmptyView()
            }
            .opacity(0)

            VStack(alignment: .leading, spacing: density.rowSpacing) {
                HStack(alignment: .top, spacing: 5) {
                    if post.isPinned {
                        Image(systemName: "pin")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, density == .compact ? 2.5 : 3.5)
                    } else if !archived && !isRead {
                        Circle()
                            .fill(Color.unreadDot)
                            .frame(width: 5.5, height: 5.5)
                            .padding(.top, density == .compact ? 6.5 : 7.5)
                    }
                    Text(post.title)
                        .font(titleFont)
                        .foregroundStyle(isRead ? Color.secondary : Color.primary)
                        .lineSpacing(density == .comfortable ? 3 : 2)
                        .lineLimit(post.isPinned ? 1 : density.maxTitleLines)
                        .multilineTextAlignment(.leading)
                    if post.statusTags.contains("聚宝盆") {
                        Text("聚宝盆")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.45, green: 0.24, blue: 0.92), in: Capsule())
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Image(systemName: icon)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(post.forum.isEmpty ? "社区" : post.forum)
                            .foregroundStyle(.secondary)
                    }

                    if post.isPromotion {
                        StatusChip(text: "推广", color: .orange)
                    }
                    ForEach(post.statusTags.filter { $0 != "聚宝盆" }.prefix(density.maxStatusTags), id: \.self) { tag in
                        StatusChip(text: tag, color: tagColor(tag))
                    }

                    Spacer(minLength: 4)

                    Avatar(url: post.avatar, name: post.author, tint: tint, size: density.avatarSize)

                    if !archived {
                        HStack(spacing: 2.5) {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 10))
                            Text(Community.formatCount(post.replies))
                        }
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                        if !post.activity.isEmpty {
                            Text(Community.shortTime(post.activity))
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    } else {
                        Text(post.author)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .contextMenu {
            Button(library.contains(post) ? "取消收藏" : "收藏到本机", systemImage: library.contains(post) ? "bookmark.slash" : "bookmark") {
                library.toggle(post)
            }
            Button("在网页版打开", systemImage: "safari") {
                library.visit(post)
                reader.openWeb(post.url, post: post)
            }
            if !post.author.isEmpty {
                Button("屏蔽作者「\(post.author)」", systemImage: "eye.slash") {
                    library.addMutedKeyword(post.author)
                }
            }
            ShareLink(item: post.url)
        }
    }

    private func tagColor(_ tag: String) -> Color {
        if tag.contains("抽奖中") || tag.contains("发卡中") || tag.contains("随机红包") || tag.contains("讨论红包") {
            return .biscuit
        }
        if tag.contains("精华") {
            return .teal
        }
        if tag.contains("投票") {
            return .indigo
        }
        return .secondary
    }
}

struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
            .lineLimit(1)
    }
}

struct BookmarkButton: View {
    let post: Post
    @Environment(Library.self) private var library

    var body: some View {
        let saved = library.contains(post)
        Button {
            library.toggle(post)
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .foregroundStyle(saved ? Color.biscuit : .primary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(saved ? "取消收藏" : "收藏到本机")
        .sensoryFeedback(.selection, trigger: saved)
    }
}
