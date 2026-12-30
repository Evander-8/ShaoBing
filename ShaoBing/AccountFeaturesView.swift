import SwiftUI

struct PointsCenterView: View {
    let userID: Int
    @State private var tab: PointsViewKind = .overview

    var body: some View {
        VStack(spacing: 0) {
            Picker("积分视图", selection: $tab) {
                ForEach(PointsViewKind.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            switch tab {
            case .overview:
                AccountList(
                    kind: .points,
                    userID: userID,
                    customPath: PointsViewKind.overview.path(userID),
                    embedded: true,
                    showPointsHero: true
                )
            case .history:
                AccountList(
                    kind: .points,
                    userID: userID,
                    customPath: PointsViewKind.history.path(userID),
                    embedded: true
                )
            case .issue:
                PointsCheckFormView(userID: userID, mode: .issue)
            case .redeem:
                PointsCheckFormView(userID: userID, mode: .redeem)
            }
        }
        .background(Color.surface)
        .navigationTitle("我的积分")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AttachmentsView: View {
    let userID: Int
    @Environment(Reader.self) private var reader
    @State private var filter: AttachmentFilter = .all

    var body: some View {
        VStack(spacing: 0) {
            Picker("附件筛选", selection: $filter) {
                ForEach(AttachmentFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            AccountList(
                kind: .attachments,
                userID: userID,
                customPath: filter.path(userID),
                embedded: true,
                showStorageHero: true
            )
        }
        .background(Color.surface)
        .navigationTitle("我的附件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("管理 / 扩容", systemImage: "safari") {
                    reader.openWeb(filter.path(userID))
                }
            }
        }
    }
}

struct SpecialReviewsView: View {
    let userID: Int
    @Environment(Reader.self) private var reader
    @State private var status: ReviewStatusFilter = .all

    var body: some View {
        VStack(spacing: 0) {
            Picker("审核状态", selection: $status) {
                ForEach(ReviewStatusFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            AccountList(
                kind: .reviews,
                userID: userID,
                customPath: status.path(userID),
                embedded: true
            )
        }
        .background(Color.surface)
        .navigationTitle("我的审核")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb(status.path(userID))
                }
            }
        }
    }
}

struct FollowingHubView: View {
    let userID: Int
    var initialTab: Int = 0
    @Environment(Reader.self) private var reader
    @State private var tab: Int

    init(userID: Int, initialTab: Int = 0) {
        self.userID = userID
        self.initialTab = initialTab
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("关注视图", selection: $tab) {
                Text("关注动态").tag(0)
                Text("我的关注").tag(1)
                Text("我的粉丝").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            switch tab {
            case 0:
                FeedView(path: AccountListKind.timeline.path(userID), showFilterBar: false)
            case 1:
                AccountList(kind: .following, userID: userID, embedded: true)
            default:
                AccountList(kind: .followers, userID: userID, embedded: true)
            }
        }
        .background(Color.surface)
        .navigationTitle("关注")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let path: String = tab == 0 ? AccountListKind.timeline.path(userID) : (tab == 1 ? AccountListKind.following.path(userID) : AccountListKind.followers.path(userID))
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb(path)
                }
            }
        }
    }
}

struct LeaderboardView: View {
    @Environment(Reader.self) private var reader
    @State private var kind: LeaderboardKind = .points
    @State private var page: LeaderboardPage?
    @State private var loading = false
    @State private var failed = false
    @State private var selectedUserID: Int?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LeaderboardKind.allCases) { item in
                        let active = kind == item
                        Button {
                            kind = item
                        } label: {
                            Text(item.fullTitle)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(active ? Color.biscuit : Color.pillTrack, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            Divider().overlay(Color.hairline)

            if loading && page == nil {
                ProgressView("正在加载榜单…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed && page == nil {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "chart.bar")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let page {
                List {
                    if !page.podium.isEmpty {
                        Section("前三名") {
                            HStack(alignment: .bottom, spacing: 10) {
                                ForEach(podiumOrder(page.podium)) { entry in
                                    if let uid = userID(for: entry) {
                                        Button {
                                            selectedUserID = uid
                                        } label: {
                                            podiumCard(entry)
                                        }
                                        .buttonStyle(.borderless)
                                    } else {
                                        podiumCard(entry)
                                    }
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                            .listRowSeparator(.hidden)
                        }
                    }

                    if let selfEntry = page.selfEntry {
                        Section("我的排名") {
                            entryRow(selfEntry)
                        }
                    }

                    Section("榜单排名") {
                        ForEach(page.entries) { entry in
                            entryRow(entry)
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await load() }
            }
        }
        .background(Color.surface)
        .navigationTitle("用户榜单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb(kind.path)
                }
            }
        }
        .task(id: kind) {
            await load()
        }
        .navigationDestination(item: $selectedUserID) { uid in
            UserProfileView(userID: uid)
        }
        .tint(.biscuit)
    }

    private func userID(for entry: LeaderboardEntry) -> Int? {
        if let url = entry.url, url.path.hasPrefix("/user/"), let uid = Int(url.path.dropFirst(6)) {
            return uid
        }
        if entry.isSelf {
            return reader.account.userID
        }
        return nil
    }

    private func podiumOrder(_ podium: [LeaderboardEntry]) -> [LeaderboardEntry] {
        guard podium.count == 3 else { return podium }
        return [podium[1], podium[0], podium[2]]
    }

    private func podiumCard(_ entry: LeaderboardEntry) -> some View {
        VStack(spacing: 6) {
            Text("#\(entry.rank)")
                .font(.caption.weight(.bold))
                .foregroundStyle(entry.rank == 1 ? Color.biscuit : .secondary)
            Avatar(url: entry.avatar, name: entry.name, tint: entry.rank == 1 ? .biscuit : .secondary, size: entry.rank == 1 ? 52 : 42)
            Text(entry.name).font(.footnote.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
            Text(entry.count).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func entryRow(_ entry: LeaderboardEntry) -> some View {
        if let uid = userID(for: entry) {
            Button {
                selectedUserID = uid
            } label: {
                HStack(spacing: 8) {
                    entryLabel(entry)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            entryLabel(entry)
        }
    }

    private func entryLabel(_ entry: LeaderboardEntry) -> some View {
        HStack(spacing: 12) {
            Text(entry.rank > 0 ? "\(entry.rank)" : "—")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(entry.isSelf ? Color.biscuit : .secondary)
                .frame(width: 28, alignment: .center)
            Avatar(url: entry.avatar, name: entry.name, tint: entry.isSelf ? .biscuit : .secondary, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.body.weight(entry.isSelf ? .semibold : .regular)).foregroundStyle(.primary).lineLimit(1)
                if !entry.group.isEmpty {
                    Text(entry.group).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            Text(entry.count).font(.footnote.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await Community.loadLeaderboard(kind)
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct AppsDirectoryView: View {
    var embedded: Bool = false
    @Environment(Reader.self) private var reader
    @State private var sort: AppDirectorySort = .popular
    @State private var apps: [OAuthAppItem] = []
    @State private var next: URL?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        let content = VStack(spacing: 0) {
            Picker("排序方式", selection: $sort) {
                ForEach(AppDirectorySort.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            List {
                ForEach(apps) { app in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(app.name).font(.body.weight(.semibold))
                            Spacer(minLength: 6)
                            if !app.heat.isEmpty {
                                Text(app.heat).font(.caption.monospacedDigit()).foregroundStyle(Color.biscuit)
                            }
                        }
                        if !app.desc.isEmpty {
                            Text(app.desc).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                        }
                        HStack {
                            Avatar(url: app.avatar, name: app.author, tint: .secondary, size: 22)
                            Text(app.author).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let launch = app.launchURL {
                                Button("访问应用") {
                                    if Community.isInternal(launch) {
                                        reader.openWeb(launch)
                                    } else {
                                        reader.openExternal(launch)
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(.biscuit)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if let next {
                    Button("加载下一页") {
                        Task { await load(pageURL: next) }
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(Color.biscuit)
                } else if failed && apps.isEmpty {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "square.stack.3d.up")
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
        }
        .background(Color.surface)
        .task(id: sort) {
            apps = []
            next = nil
            await load()
        }
        .tint(.biscuit)

        if embedded {
            content
        } else {
            content
                .navigationTitle("应用广场")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink("应用接入") { OAuthIntegrationView() }
                    }
                }
        }
    }

    @MainActor private func load(pageURL: URL? = nil) async {
        guard !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let result = try await Community.loadOAuthApps(sort: sort, pageURL: pageURL)
            try Task.checkCancellation()
            if pageURL == nil {
                apps = result.apps
            } else {
                let ids = Set(apps.map(\.id))
                apps.append(contentsOf: result.apps.filter { !ids.contains($0.id) })
            }
            next = result.next
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct NodesHubView: View {
    var initialTab: NodeTabKind = .recommended
    var embedded: Bool = false
    @Environment(Reader.self) private var reader
    @State private var tab: NodeTabKind
    @State private var nodes: [NodeTag] = []
    @State private var posts: [Post] = []
    @State private var next: URL?
    @State private var loading = false
    @State private var failed = false

    init(initialTab: NodeTabKind = .recommended, embedded: Bool = false) {
        self.initialTab = initialTab
        self.embedded = embedded
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        let content = VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NodeTabKind.allCases) { item in
                        let active = tab == item
                        Button {
                            tab = item
                        } label: {
                            Text(item.title)
                                .font(.caption.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(active ? Color.biscuit : Color.pillTrack, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    NavigationLink(value: Route.search(.node)) {
                        Label("搜索", systemImage: "magnifyingglass")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.pillTrack, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            Divider().overlay(Color.hairline)

            List {
                if tab == .topics {
                    ForEach(posts) { post in
                        PostRow(post: post).padding(.vertical, 3)
                    }
                } else {
                    ForEach(nodes) { node in
                        NavigationLink(value: Route.node(node)) {
                            HStack(alignment: .top, spacing: 10) {
                                Avatar(url: node.avatar, name: node.name, tint: .biscuit, size: 32)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(node.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                        if !node.tag.isEmpty {
                                            StatusChip(text: node.tag, color: .teal)
                                        }
                                        Spacer(minLength: 4)
                                        if !node.count.isEmpty {
                                            Text("\(node.count) 篇").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                    }
                                    if !node.desc.isEmpty {
                                        Text(node.desc).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    let meta = [node.author, node.updated].filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !meta.isEmpty {
                                        Text(meta).font(.caption2).foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowInsets(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16))
                        .listRowSeparatorTint(Color.hairline)
                        .listRowBackground(Color.surface)
                    }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if let next {
                    Button("加载下一页") {
                        Task { await load(pageURL: next) }
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(Color.biscuit)
                } else if failed && nodes.isEmpty && posts.isEmpty {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "number")
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                    .listRowSeparator(.hidden)
                } else if !loading && nodes.isEmpty && posts.isEmpty {
                    ContentUnavailableView("暂无内容", systemImage: "tray", description: Text(tab == .mine || tab == .followed ? "登录后可查看你的节点" : "可切换其他页签或下拉刷新"))
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await load() }
        }
        .background(Color.surface)
        .task(id: tab) {
            nodes = []
            posts = []
            next = nil
            await load()
        }

        if embedded {
            content
        } else {
            content
                .navigationTitle("节点中心")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("打开站内页面", systemImage: "safari") {
                            reader.openWeb(tab.path)
                        }
                    }
                }
                .tint(.biscuit)
        }
    }

    @MainActor private func load(pageURL: URL? = nil) async {
        guard !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let result = try await Community.loadNodesPage(tab, pageURL: pageURL)
            try Task.checkCancellation()
            if pageURL == nil {
                nodes = result.nodes
                posts = result.posts
            } else {
                let nids = Set(nodes.map(\.id))
                nodes.append(contentsOf: result.nodes.filter { !nids.contains($0.id) })
                let pids = Set(posts.map(\.id))
                posts.append(contentsOf: result.posts.filter { !pids.contains($0.id) })
            }
            next = result.next
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
