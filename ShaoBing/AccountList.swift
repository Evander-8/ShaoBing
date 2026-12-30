import SwiftUI

struct AccountList: View {
    let kind: AccountListKind
    let userID: Int
    var customPath: String? = nil
    var embedded: Bool = false
    var settingsPath: String? = nil
    var showPointsHero: Bool = false
    var showStorageHero: Bool = false
    var actionTitle: String? = nil
    var actionPath: String? = nil

    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.infoDensity) private var density
    @State private var posts: [Post] = []
    @State private var records: [AccountRecord] = []
    @State private var pointsSummary: PointsSummary?
    @State private var storageSummary: StorageSummary?
    @State private var storageActionConfig: AttachmentActionConfig?
    @State private var expandingStorage = false
    @State private var confirmingExpand = false
    @State private var storageBanner: String?
    @State private var next: URL?
    @State private var loading = false
    @State private var loaded = false
    @State private var failedURL: URL?
    @State private var requested: URL?

    private var base: URL { Community.url(customPath ?? kind.path(userID)) }

    var body: some View {
        let list = List {
            if reader.account.userID == userID {
                if showPointsHero, let summary = pointsSummary {
                    pointsHeroCard(summary)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                }
                if showStorageHero, let storage = storageSummary {
                    storageHeroCard(storage)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                }
                ForEach(posts) { post in
                    PostRow(post: post).padding(.vertical, max(1, density.accountVerticalPadding - 1))
                }
                ForEach(records.indices, id: \.self) { index in
                    recordRow(records[index])
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if let target = failedURL ?? next {
                    Button(failedURL != nil ? "加载失败，点击重试" : "加载下一页") { requested = target }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(Color.biscuit)
                } else if loaded && posts.isEmpty && records.isEmpty {
                    ContentUnavailableView("暂无记录", systemImage: "tray", description: Text("可下拉刷新或打开站内页面查看"))
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .onChange(of: reader.account.userID) { _, id in
            if !embedded && id != userID { dismiss() }
        }
        .task(id: base) {
            posts = []
            records = []
            next = nil
            loaded = false
            failedURL = nil
            pointsSummary = nil
            storageSummary = nil
            await load(base)
        }
        .task(id: requested) {
            if let requested {
                await load(requested)
                self.requested = nil
            }
        }
        .refreshable { await load(base) }
        .tint(.biscuit)

        if embedded {
            list
        } else {
            list
                .navigationTitle(kind.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if settingsPath != nil && kind == .notifications {
                            NavigationLink { ReaderSettings() } label: {
                                Image(systemName: "gearshape")
                            }
                            .accessibilityLabel("通知设置")
                        } else if let settingsPath {
                            Button("设置", systemImage: "gearshape") { reader.openWeb(settingsPath) }
                        }
                        if let actionTitle, let actionPath {
                            Button(actionTitle) { reader.openWeb(actionPath) }
                        }
                        Button("打开站内页面", systemImage: "safari") { reader.openWeb(base) }
                            .disabled(reader.account.userID != userID)
                    }
                }
        }
    }

    private func pointsHeroCard(_ summary: PointsSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("积分总额")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(summary.total)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(Color.biscuit)
                .monospacedDigit()
            if !summary.subtitle.isEmpty {
                Text(summary.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
    }

    private func storageHeroCard(_ storage: StorageSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("附件空间")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !storage.available.isEmpty {
                    Text("\(storage.available) 可用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.biscuit)
                        .monospacedDigit()
                }
            }
            ProgressView(value: storage.percent, total: 100)
                .tint(storage.percent > 85 ? .red : .biscuit)
            HStack(spacing: 0) {
                storageStat("已使用", storage.used)
                storageStat("空间上限", storage.limit)
                storageStat("可用空间", storage.available)
            }
            if !storage.note.isEmpty {
                Text(storage.note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Button {
                confirmingExpand = true
            } label: {
                Label(expandingStorage ? "正在扩容…" : (storageActionConfig?.expandButtonTitle.isEmpty == false ? (storageActionConfig?.expandButtonTitle ?? "使用 1 烧饼 扩容 100MB") : "使用 1 烧饼 扩容 100MB"), systemImage: "plus.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.biscuit)
            }
            .buttonStyle(.borderless)
            .disabled(expandingStorage || (storageActionConfig?.expandCSRF.isEmpty ?? true))
            .alert("确认消耗烧饼扩容附件空间？", isPresented: $confirmingExpand) {
                Button("确认扩容") { Task { await expandStorage() } }
                Button("取消", role: .cancel) {}
            }
            if let storageBanner {
                Text(storageBanner).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
    }

    private func storageStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value.isEmpty ? "—" : value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func recordRow(_ record: AccountRecord) -> some View {
        if let url = record.url, kind == .nodes, url.path.hasPrefix("/node/"), let id = Int(url.lastPathComponent) {
            NavigationLink(value: Route.node(NodeTag(id: id, name: record.title, count: ""))) { recordLabel(record) }
        } else if let url = record.url, Community.isInternal(url), url.path.hasPrefix("/topic/"), let id = Int(url.path.dropFirst(7)) {
            let topicTitle = record.subtitle.isEmpty || kind == .reviews || kind == .replies ? record.title : record.subtitle
            NavigationLink(value: Route.topic(Post(id: id, title: topicTitle, author: "", forum: ""))) {
                recordLabel(record)
            }
        } else if let url = record.url, Community.isInternal(url), url.path.hasPrefix("/user/"), let id = Int(url.path.dropFirst(6)) {
            NavigationLink(value: Route.userProfile(id)) { recordLabel(record) }
        } else if let url = record.url {
            Button { reader.openWeb(url) } label: { recordLabel(record) }.buttonStyle(.plain)
        } else {
            recordLabel(record)
        }
    }

    private func recordLabel(_ record: AccountRecord) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if kind == .followers || kind == .following || kind == .notifications {
                Avatar(url: record.avatar, name: record.title, tint: .biscuit, size: 38)
            } else if kind == .attachments {
                if let preview = record.preview {
                    Avatar(url: preview, name: record.title, tint: .secondary, size: 42)
                } else {
                    Image(systemName: "paperclip")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !record.badge.isEmpty {
                        StatusChip(text: record.badge, color: kind == .notifications ? .blue : .biscuit)
                    }
                    Spacer(minLength: 4)
                    if !record.value.isEmpty {
                        Text(record.value)
                            .font(.footnote.weight(kind == .points || kind == .rewards || kind == .jubaopen ? .semibold : .regular).monospacedDigit())
                            .lineLimit(1)
                            .foregroundStyle(valueColor(for: record))
                            .layoutPriority(1)
                    }
                }
                if !record.subtitle.isEmpty {
                    Text(record.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(density.maxSubtitleLines)
                }
                if !record.meta.isEmpty {
                    Text(record.meta)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, density.accountVerticalPadding)
        .contentShape(Rectangle())
    }

    private func valueColor(for record: AccountRecord) -> Color {
        if kind == .points || kind == .rewards || kind == .jubaopen {
            return record.isNegative ? .secondary : .biscuit
        }
        return .secondary
    }

    @MainActor private func load(_ url: URL) async {
        guard !loading, reader.account.userID == userID, kind.matches(url, userID: userID) else { return }
        let revision = reader.accountRevision
        loading = true
        defer { loading = false }
        do {
            let page = try await Community.load(url, accountList: kind, userID: userID)
            try Task.checkCancellation()
            guard revision == reader.accountRevision, reader.account.userID == userID, url == base || requested == url else { return }
            guard page.account != .unknown else { throw URLError(.cannotParseResponse) }
            reader.acceptAccount(page.account)
            guard page.account.userID == userID else { return }
            if url == base {
                posts = page.posts
                records = page.records
                pointsSummary = page.pointsSummary
                storageSummary = page.storageSummary
            } else {
                let ids = Set(posts.map(\.id))
                posts.append(contentsOf: page.posts.filter { !ids.contains($0.id) })
                records.append(contentsOf: page.records)
            }
            next = page.next.flatMap { kind.matches($0, userID: userID) ? $0 : nil }
            if showStorageHero && url == base {
                storageActionConfig = try? await Slice4Services.loadAttachmentConfig(userID: userID, path: customPath ?? kind.path(userID))
            }
            loaded = true
            failedURL = nil
            if kind == .notifications && url == base {
                await NotificationMonitor.shared.markViewedInApp(expectedUserID: userID)
            }
        } catch {
            if !Task.isCancelled { failedURL = url }
        }
    }

    @MainActor private func expandStorage() async {
        guard let cfg = storageActionConfig, !cfg.expandCSRF.isEmpty else { return }
        expandingStorage = true
        defer { expandingStorage = false }
        let res = (try? await Slice4Services.expandAttachmentStorage(config: cfg, referer: base)) ?? (false, "扩容失败")
        storageBanner = res.1
        if res.0 { await load(base) }
    }
}
