import SwiftUI
import PhotosUI

struct NativeSearchView: View {
    var initialScope: SearchScope = .title
    @State private var scope: SearchScope
    @State private var query = ""
    @State private var config: SearchConfig?
    @State private var result: SearchResultsPage?
    @State private var sort: SearchSort = .relevance
    @State private var searching = false
    @State private var errorMessage: String?
    @State private var pendingChargeConfirm = false
    @Environment(Reader.self) private var reader
    @Environment(Library.self) private var library

    init(initialScope: SearchScope = .title) {
        self.initialScope = initialScope
        _scope = State(initialValue: initialScope)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索\(scope.title)…", text: $query)
                        .submitLabel(.search)
                        .onSubmit { triggerSearch() }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 10))

                Button("搜索") { triggerSearch() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.biscuit)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SearchScope.allCases) { item in
                        let active = scope == item
                        Button {
                            scope = item
                            result = nil
                            errorMessage = nil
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
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if let config, config.cost > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    Text("当前范围搜索每次消耗 \(config.cost) 积分（余额 \(config.balance)）")
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }

            Divider().overlay(Color.hairline)

            List {
                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(.red)
                }

                if searching && result == nil {
                    ProgressView("正在搜索…").frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if let result {
                    if !result.summary.isEmpty {
                        Section {
                            HStack {
                                Text(result.summary).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    ForEach(SearchSort.allCases) { opt in
                                        Button(opt.title) {
                                            sort = opt
                                            Task { await applySort(opt) }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 2) {
                                        Text(sort.title)
                                        Image(systemName: "chevron.down").font(.system(size: 10))
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.biscuit)
                                }
                            }
                        }
                    }

                    if result.items.isEmpty {
                        ContentUnavailableView("未找到匹配结果", systemImage: "magnifyingglass")
                            .listRowSeparator(.hidden)
                    } else {
                        ForEach(result.items) { item in
                            resultRow(item)
                        }
                        if let next = result.next {
                            Button("加载下一页") {
                                Task { await loadPage(next) }
                            }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(Color.biscuit)
                        }
                    }
                } else {
                    if !library.searchHistory.isEmpty {
                        Section {
                            ForEach(library.searchHistory, id: \.self) { term in
                                HStack(spacing: 10) {
                                    Button {
                                        query = term
                                        triggerSearch()
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "clock")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                            Text(term)
                                                .font(.subheadline)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    Button {
                                        library.removeSearch(term)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("删除搜索记录\(term)")
                                }
                            }
                        } header: {
                            HStack {
                                Text("搜索历史")
                                Spacer()
                                Button("清空") {
                                    library.clearSearchHistory()
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        ContentUnavailableView("站内搜索", systemImage: "magnifyingglass", description: Text("输入关键词搜索社区中的主题、回帖、用户和节点"))
                            .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.plain)
        }
        .background(Color.surface)
        .navigationTitle("站内搜索")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scope) {
            config = try? await SearchService.loadConfig(scope: scope)
        }
        .alert("确认积分搜索？", isPresented: $pendingChargeConfirm) {
            Button("确认扣除 \(config?.cost ?? 0) 积分并搜索") {
                Task { await executeSearch(chargeConfirmed: true) }
            }
            Button("取消", role: .cancel) {}
        }
        .tint(.biscuit)
    }

    @ViewBuilder private func resultRow(_ item: SearchResultItem) -> some View {
        if let url = item.url, url.path.hasPrefix("/topic/"), let id = Int(url.path.dropFirst(7)) {
            NavigationLink(value: Route.topic(Post(id: id, title: item.title, author: "", forum: ""))) {
                rowContent(item)
            }
        } else if let url = item.url, url.path.hasPrefix("/user/"), let id = Int(url.path.dropFirst(6)) {
            NavigationLink(value: Route.userProfile(id)) {
                rowContent(item)
            }
        } else if let url = item.url, url.path.hasPrefix("/node/"), let id = Int(url.path.dropFirst(6)) {
            NavigationLink(value: Route.node(NodeTag(id: id, name: item.title, count: ""))) {
                rowContent(item)
            }
        } else if let url = item.url {
            Button { reader.openWeb(url) } label: { rowContent(item) }.buttonStyle(.plain)
        } else {
            rowContent(item)
        }
    }

    private func rowContent(_ item: SearchResultItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            if !item.snippet.isEmpty {
                Text(item.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if !item.meta.isEmpty {
                Text(item.meta)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    private func triggerSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !searching else { return }
        library.recordSearch(trimmed)
        if let config, config.cost > 0 {
            pendingChargeConfirm = true
        } else {
            Task { await executeSearch(chargeConfirmed: false) }
        }
    }

    @MainActor private func executeSearch(chargeConfirmed: Bool) async {
        searching = true
        errorMessage = nil
        defer { searching = false }
        do {
            let cfg: SearchConfig
            if let existing = config, !existing.csrf.isEmpty, existing.scope == scope {
                cfg = existing
            } else {
                cfg = try await SearchService.loadConfig(scope: scope)
                config = cfg
            }
            guard !cfg.csrf.isEmpty else {
                errorMessage = "未获取到搜索凭证，请确认已登录。"
                return
            }
            result = try await SearchService.search(config: cfg, query: query, scope: scope, chargeConfirmed: chargeConfirmed)
            sort = .relevance
        } catch {
            errorMessage = "搜索失败：\(error.localizedDescription)"
        }
    }

    @MainActor private func applySort(_ newSort: SearchSort) async {
        guard let currentURL = result?.currentURL, var comps = URLComponents(url: currentURL, resolvingAgainstBaseURL: false) else { return }
        var items = (comps.queryItems ?? []).filter { $0.name != "sort" && $0.name != "p" }
        items.append(URLQueryItem(name: "sort", value: newSort.rawValue))
        comps.queryItems = items
        guard let target = comps.url else { return }
        searching = true
        defer { searching = false }
        result = try? await SearchService.loadPage(target)
    }

    @MainActor private func loadPage(_ url: URL) async {
        searching = true
        defer { searching = false }
        do {
            let next = try await SearchService.loadPage(url)
            if let existing = result {
                let ids = Set(existing.items.map(\.id))
                result = SearchResultsPage(summary: next.summary, items: existing.items + next.items.filter { !ids.contains($0.id) }, next: next.next, currentURL: next.currentURL)
            } else {
                result = next
            }
        } catch {
            errorMessage = "加载下一页失败：\(Community.friendlyError(error))"
        }
    }
}

struct DirectMessageChatView: View {
    let threadURL: URL
    let initialName: String

    @State private var thread: DirectMessageThreadPage?
    @State private var loading = false
    @State private var sending = false
    @State private var errorMessage: String?
    @State private var draft = ""
    @State private var quoted: DirectMessageBubble?
    @State private var pickedPhoto: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let thread {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                ForEach(thread.messages) { msg in
                                    bubble(msg).id(msg.id)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                        .onAppear {
                            if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                        .onChange(of: thread.messages.count) { _, _ in
                            if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    .refreshable { await load() }
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "envelope")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ProgressView("正在加载会话…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Color.hairline)

            if let quoted {
                HStack(spacing: 8) {
                    Text("引用：\(quoted.content)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button { self.quoted = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.pillTrack)
            }

            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                }
                .disabled(sending || thread == nil)

                TextField("输入私信内容…", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 12))

                Button {
                    Task { await sendMessage() }
                } label: {
                    if sending {
                        ProgressView().frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(canSend ? Color.biscuit : Color.secondary.opacity(0.4))
                    }
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.surface)
        }
        .background(Color.surface)
        .navigationTitle(thread?.partnerName.isEmpty == false ? (thread?.partnerName ?? initialName) : initialName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await load() }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task { await sendPhoto(item) }
        }
        .tint(.biscuit)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending && thread != nil
    }

    private func bubble(_ msg: DirectMessageBubble) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if msg.isMine { Spacer(minLength: 44) }
            if !msg.isMine {
                Avatar(url: msg.avatar, name: msg.sender, tint: .biscuit, size: 32)
            }
            VStack(alignment: msg.isMine ? .trailing : .leading, spacing: 4) {
                Text(msg.content)
                    .font(.subheadline)
                    .foregroundStyle(msg.isMine ? .white : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(msg.isMine ? Color.biscuit : Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
                    .textSelection(.enabled)
                    .contextMenu {
                        Button("引用此消息", systemImage: "quote.bubble") { quoted = msg }
                        Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = msg.content }
                    }
                Text(msg.time).font(.caption2).foregroundStyle(.tertiary)
            }
            if !msg.isMine { Spacer(minLength: 44) }
        }
    }

    @MainActor private func load() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let loaded = try await DirectMessageService.loadThread(url: threadURL)
            try Task.checkCancellation()
            thread = loaded
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    @MainActor private func sendMessage() async {
        guard let thread else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        errorMessage = nil
        defer { sending = false }
        do {
            let updated = try await DirectMessageService.send(thread: thread, content: text, quoteID: quoted?.id ?? "")
            self.thread = updated
            draft = ""
            quoted = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor private func sendPhoto(_ item: PhotosPickerItem) async {
        guard let thread else { return }
        sending = true
        defer {
            sending = false
            pickedPhoto = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let updated = try await DirectMessageService.send(
                thread: thread,
                content: draft.trimmingCharacters(in: .whitespacesAndNewlines),
                quoteID: quoted?.id ?? "",
                imageData: data,
                filename: "dm-\(Int(Date.now.timeIntervalSince1970)).\(ext)",
                mimeType: mime
            )
            self.thread = updated
            draft = ""
            quoted = nil
        } catch {
            errorMessage = "图片发送失败：\(error.localizedDescription)"
        }
    }
}

struct UserProfileView: View {
    let userID: Int
    @Environment(Reader.self) private var reader
    @State private var tab: UserProfileTab = .topics
    @State private var profile: UserProfilePage?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if let profile {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 14) {
                                Avatar(url: profile.avatar, name: profile.name, tint: .biscuit, size: 58)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profile.name).font(.title3.bold()).lineLimit(2)
                                    HStack(spacing: 8) {
                                        Text("UID \(String(profile.id))").monospacedDigit()
                                        if !profile.group.isEmpty { Text(profile.group) }
                                    }
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    if !profile.title.isEmpty {
                                        HStack(spacing: 4) {
                                            Text(profile.title)
                                            if !profile.serial.isEmpty {
                                                Text(profile.serial).monospacedDigit()
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 4)
                                                    .background(.pink, in: RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                        .font(.caption.weight(.semibold)).foregroundStyle(.pink)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                                Spacer()
                            }

                            if !profile.stats.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                    statBox("主题", profile.stats["topics"])
                                    statBox("回复", profile.stats["replies"])
                                    statBox("积分", profile.stats["points"])
                                    statBox("粉丝", profile.stats["followers"])
                                    statBox("关注", profile.stats["following"])
                                    statBox("烧饼", profile.stats["wallet"])
                                }
                            }

                            if reader.account.userID != userID {
                                NavigationLink(value: Route.dmThread(url: Community.url("/direct_messages/\(userID)"), name: profile.name)) {
                                    Label("发送私信", systemImage: "envelope.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(Color.biscuit, in: RoundedRectangle(cornerRadius: 10))
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section {
                        Picker("主页标签", selection: $tab) {
                            ForEach(UserProfileTab.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowSeparator(.hidden)

                        if tab == .replies {
                            if profile.replies.isEmpty && !loading {
                                Text("暂无可显示的回帖").font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                ForEach(profile.replies.indices, id: \.self) { idx in
                                    let rec = profile.replies[idx]
                                    if let u = rec.url, u.path.hasPrefix("/topic/"), let tid = Int(u.path.dropFirst(7)) {
                                        NavigationLink(value: Route.topic(Post(id: tid, title: rec.title, author: "", forum: ""))) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(rec.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                                if !rec.subtitle.isEmpty {
                                                    Text(rec.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                                }
                                            }
                                            .padding(.vertical, 2)
                                        }
                                    }
                                }
                            }
                        } else {
                            if profile.posts.isEmpty && !loading {
                                Text(tab == .favorites ? "暂无公开收藏" : "暂无可显示的主题").font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                ForEach(profile.posts) { post in
                                    PostRow(post: post).padding(.vertical, 2)
                                }
                            }
                        }

                        if loading {
                            ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                        } else if let next = profile.next {
                            Button("加载下一页") { Task { await loadMore(next) } }
                                .frame(maxWidth: .infinity)
                                .foregroundStyle(Color.biscuit)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            } else if failed {
                ContentUnavailableView {
                    Label("主页加载失败", systemImage: "person.crop.circle")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在加载用户主页…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle(profile?.name ?? "用户主页")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: tab) { await load() }
        .tint(.biscuit)
    }

    private func statBox(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 2) {
            Text(value ?? "—").font(.subheadline.weight(.bold).monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 8))
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await UserProfileService.load(userID: userID, tab: tab)
            try Task.checkCancellation()
            profile = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    @MainActor private func loadMore(_ url: URL) async {
        guard !loading, let current = profile else { return }
        loading = true
        defer { loading = false }
        if let more = try? await UserProfileService.load(userID: userID, tab: tab, pageURL: url) {
            let postIDs = Set(current.posts.map(\.id))
            profile = UserProfilePage(
                id: current.id, name: current.name, avatar: current.avatar,
                group: current.group, title: current.title, serial: current.serial,
                stats: current.stats,
                posts: current.posts + more.posts.filter { !postIDs.contains($0.id) },
                replies: current.replies + more.replies,
                next: more.next
            )
        }
    }
}
