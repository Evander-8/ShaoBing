import SwiftUI

private struct ReplySheetContext: Identifiable {
    let id = UUID()
    let target: TopicReply?
}

private struct ReplyEditTarget: Identifiable {
    let id: Int
    let url: URL
    let floor: Int
}

@MainActor var activeScreenBounds: CGRect {
    for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene, windowScene.activationState == .foregroundActive else { continue }
        return windowScene.screen.bounds
    }
    return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds }.first
        ?? CGRect(x: 0, y: 0, width: 390, height: 844)
}

struct TopicDetailView: View {
    let post: Post
    let initialFloor: Int?
    @Environment(Reader.self) private var reader

    init(post: Post, initialFloor: Int? = nil) {
        self.post = post
        self.initialFloor = initialFloor
    }

    var body: some View {
        let uid = reader.account.userID
        let revision = reader.accountRevision
        TopicReaderView(post: post, initialFloor: initialFloor, uid: uid, revision: revision)
            .id([post.id, initialFloor ?? -1, uid ?? 0, revision])
    }
}

private struct TopicReaderView: View {
    let post: Post
    let initialFloor: Int?
    let uid: Int?
    let revision: Int
    @Environment(Library.self) private var library
    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("incognitoMode") private var incognito = false
    @State private var reading: ReadingState
    @State private var showNavTitle = false
    @State private var viewerState: ImageViewerState?
    @State private var activeReply: ReplySheetContext?
    @State private var pendingReplyNotice: String?
    @State private var showDonateSheet = false
    @State private var editingTopic = false
    @State private var editingReply: ReplyEditTarget?
    @State private var pendingDelete: DeleteActionForm?
    @State private var selectedNode: NodeTag?
    @State private var searching = false
    @State private var askingFloor = false
    @State private var floorInput = ""
    private var detail: TopicDetail? { reading.detail }
    private var currentAccount: Bool { reader.accountRevision == revision && reader.account.userID == uid }

    init(post: Post, initialFloor: Int?, uid: Int?, revision: Int) {
        self.post = post
        self.initialFloor = initialFloor
        self.uid = uid
        self.revision = revision
        _reading = State(initialValue: ReadingState(post: post))
    }

    var body: some View {
        content
            .background(Color.surface)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarItems }
            .toolbar(.hidden, for: .tabBar)
            .fullScreenCover(item: $viewerState) { state in
                FullscreenImageViewer(urls: state.urls, initialIndex: state.index)
            }
            .sheet(isPresented: $searching) {
                if let detail {
                    ReadingSearchView(detail: detail, pages: reading.pages) { match in
                        Task { await reading.jump(match.floor, hint: match.page, block: match.block) }
                    }
                }
            }
            .sheet(item: $activeReply, onDismiss: {
                if let notice = pendingReplyNotice {
                    pendingReplyNotice = nil
                    reading.notice = notice
                }
            }) { context in
                NativeReplySheet(topicID: post.id, topicTitle: detail?.title ?? post.title,
                                 topicAuthor: detail?.author ?? post.author, forumID: detail?.forumID ?? post.forumID ?? 1,
                                 replyTarget: context.target, onPosted: {
                    Task { await reading.refresh(token: reader.refreshToken, reveal: context.target?.floor) }
                }, onNotice: { message in
                    pendingReplyNotice = message
                })
            }
            .sheet(isPresented: $showDonateSheet) {
                NativeDonateSheet(topicID: post.id, topicTitle: detail?.title ?? post.title)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $editingTopic) {
                if let url = detail?.editURL { ContentEditSheet(editURL: url) { reload() } }
            }
            .sheet(item: $editingReply) { target in
                ContentEditSheet(editURL: target.url, forumID: detail?.forumID ?? post.forumID ?? 1, floor: target.floor) { reload() }
            }
            .alert("跳转楼层", isPresented: $askingFloor) {
                TextField("输入楼层号", text: $floorInput).keyboardType(.numberPad)
                Button("跳转") { if let floor = Int(floorInput) { jump(floor) } }
                    .disabled((Int(floorInput) ?? -1) < 0)
                Button("取消", role: .cancel) {}
            } message: { Text("输入 0 返回主帖") }
            .alert(pendingDelete?.title ?? "确认删除", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { form in
                Button(form.quotedCost > 0 ? "支付 \(form.quotedCost) 积分并删除" : "确认删除", role: .destructive) { performDelete(form) }
                    .disabled(reading.busy || form.quotedCost < 0)
                Button("取消", role: .cancel) {}
            } message: { form in Text(form.displayMessage) }
            .alert("操作提示", isPresented: Binding(get: { reading.notice != nil }, set: { if !$0 { reading.notice = nil } })) {
                Button("确定", role: .cancel) {}
            } message: { Text(reading.notice ?? "") }
            .navigationDestination(item: $selectedNode) { node in RouteDestination(route: .node(node)) }
            .task { if !incognito, currentAccount { library.visit(post) } }
            .task(id: reader.refreshToken) { await open() }
            .onChange(of: scenePhase) { _, phase in if phase == .background { saveProgress() } }
            .onChange(of: incognito) { _, _ in reading.resetTracking() }
            .onDisappear { saveProgress() }
    }

    private var allImages: [URL] {
        guard let detail else { return [] }
        var urls: [URL] = []
        for block in detail.blocks {
            if case .image(let url, _) = block, !url.path.lowercased().contains("/sticker_pack/") { urls.append(url) }
        }
        for reply in detail.replies {
            for block in reply.blocks {
                if case .image(let url, _) = block, !url.path.lowercased().contains("/sticker_pack/") { urls.append(url) }
            }
        }
        return urls
    }

    private var forumInfo: Forum? {
        if let fid = detail?.forumID ?? post.forumID,
           let match = Forum.all.first(where: { $0.id == fid }) {
            return match
        }
        let name = detail?.forum.isEmpty == false ? detail!.forum : post.forum
        return Forum.all.first { $0.title == name }
    }

    private var tint: Color { forumInfo?.color ?? .secondary }

    private func openImage(_ tappedURL: URL) {
        let list = allImages
        let idx = list.firstIndex(of: tappedURL) ?? 0
        viewerState = ImageViewerState(urls: list.isEmpty ? [tappedURL] : list, index: idx)
    }

    private func replyTo(_ reply: TopicReply) {
        if reader.account.userID == nil {
            reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
        } else {
            activeReply = ReplySheetContext(target: reply)
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(detail?.title ?? post.title)
                .font(.title3.bold())
                .lineSpacing(4)
                .textSelection(.enabled)

            HStack(spacing: 6) {
                Image(systemName: forumInfo?.icon ?? "bubble.left.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(detail?.forum.isEmpty == false ? detail!.forum : post.forum)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                let repliesNum = detail?.repliesCount ?? post.replyCount
                Text("\(Community.formatCount(repliesNum)) 条回复")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if let tags = detail?.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(tags) { tag in
                            Button {
                                selectedNode = tag
                            } label: {
                                Text(tag.name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            HStack(alignment: .center, spacing: 10) {
                Avatar(
                    url: detail?.avatar ?? post.avatar,
                    name: detail?.author ?? post.author,
                    tint: tint,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(detail?.author.isEmpty == false ? detail!.author : post.author)
                            .font(.subheadline.weight(.semibold))
                        if let title = detail?.authorTitle, !title.isEmpty {
                            Text(title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text("楼主")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 4))
                    }
                    if let uid = detail?.authorUID, !uid.isEmpty {
                        Text(uid)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Text(detail?.time.isEmpty == false ? detail!.time : post.activity)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func bodyFooter(_ detail: TopicDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                if !detail.editedNote.isEmpty {
                    Text(detail.editedNote)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                ForEach(detail.activities.indices, id: \.self) { index in
                    TopicActivityView(card: detail.activities[index], topicID: detail.id, verify: {
                        if reader.account.userID == nil {
                            reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                        } else {
                            activeReply = ReplySheetContext(target: nil)
                        }
                    }, vote: submitVote)
                    .disabled(reading.busy)
                }

                HStack(spacing: 16) {
                    Button {
                        if reader.account.userID == nil {
                            reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                        } else {
                            showDonateSheet = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: detail.likes > 0 ? "heart.fill" : "heart")
                                .foregroundStyle(detail.likes > 0 ? Color.pink : .secondary)
                            Text(detail.likes > 0 ? "\(detail.likes)" : "点赞")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    .buttonStyle(.borderless)

                    Spacer()

                    Button {
                        if reader.account.userID == nil {
                            reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                        } else {
                            activeReply = ReplySheetContext(target: nil)
                        }
                    } label: {
                        Image(systemName: "arrowshape.turn.up.left")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)

                    ShareLink(item: post.url) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            Divider().overlay(Color.hairline).padding(.top, 14)
        }
    }


    private func loginGateView(_ detail: TopicDetail) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.circle")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("共有 \(detail.repliesCount) 条回复，登录后可见")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("登录查看评论") {
                    reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                }
                .buttonStyle(.borderedProminent)
                Button("网页版阅读") {
                    reader.openWeb(post.url, post: post)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .background(Color.pillTrack.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private func recommendedNodesSection(_ nodes: [NodeTag]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Color.hairline)
            Text("相关节点")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(nodes) { node in
                        Button {
                            selectedNode = node
                        } label: {
                            HStack(spacing: 4) {
                                Text(node.name)
                                if !node.count.isEmpty {
                                    Text(node.count).foregroundStyle(.tertiary).monospacedDigit()
                                }
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.pillTrack, in: Capsule())
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                if reader.account.userID == nil {
                    reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                } else {
                    activeReply = ReplySheetContext(target: nil)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left")
                        .font(.subheadline)
                    Text("回复话题")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.pillTrack, in: Capsule())
            }
            .buttonStyle(.plain)

            if reading.busy { ProgressView().controlSize(.small) }
            readingMenu
            BookmarkButton(post: post)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.surface)
    }

}

private extension TopicReaderView {
    var content: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                List {
                    headerSection
                        .id("floor-0")
                        .onAppear {
                            showNavTitle = false
                            reading.appeared(0, page: detail?.currentPage ?? 1)
                        }
                        .onDisappear {
                            if let detail {
                                showNavTitle = true
                                reading.disappeared(0, page: detail.currentPage)
                            }
                        }
                        .readingBackground(reading.highlighted == "floor-0")
                    if let detail {
                        ForEach(detail.blocks.indices, id: \.self) { i in
                            ContentBlockView(block: detail.blocks[i], onTapImage: openImage)
                                .id("block-\(i)")
                                .padding(.horizontal, 16).padding(.vertical, 6)
                                .readingBackground(reading.highlighted == "block-\(i)")
                        }
                        bodyFooter(detail).readingBackground()
                        replies(detail)
                        if !detail.recommendedNodes.isEmpty {
                            recommendedNodesSection(detail.recommendedNodes).padding(.bottom, 24).readingBackground()
                        }
                    } else if let error = reading.loadError {
                        VStack(spacing: 12) {
                            Text(error).font(.subheadline).foregroundStyle(.secondary)
                            HStack {
                                Button("重试") { Task { await open() } }.buttonStyle(.borderedProminent)
                                Button("用网页打开") { reader.openWeb(post.url, post: post) }.buttonStyle(.bordered)
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40).readingBackground()
                    } else {
                        ProgressView("正在加载正文…").frame(maxWidth: .infinity).padding(.vertical, 48).readingBackground()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 1)
                .refreshable { if !reading.busy { await reading.refresh(token: reader.refreshToken) } }
                .task(id: reading.scroll) {
                    guard let request = reading.scroll else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(request.target, anchor: .top)
                    if reading.highlighted != nil {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    }
                    reading.finishScroll(request)
                }
                Divider().overlay(Color.hairline)
                bottomBar
            }
        }
    }

    @ViewBuilder func replies(_ detail: TopicDetail) -> some View {
        HStack {
            Text(reading.index.selection == .all ? "全部回复 \(detail.repliesCount)" : reading.index.selection.label)
                .font(.subheadline.weight(.semibold)).lineLimit(1)
            if reading.index.selection != .all {
                Button("清除") { reading.filter(.all) }.buttonStyle(.borderless).font(.caption)
            }
            Spacer()
            if !detail.replies.isEmpty {
                Button(reading.index.reversed ? "最新回复" : "最早回复", systemImage: "arrow.up.arrow.down") { reading.toggleOrder() }
                    .buttonStyle(.borderless).font(.footnote.weight(.medium))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).id("replies").readingBackground()
        if detail.repliesLoginRequired {
            loginGateView(detail).readingBackground()
        } else {
            if reading.index.rows.isEmpty {
                Text(reading.index.selection == .all ? "暂无回复" : "本页没有该作者的回复")
                    .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    .padding(.vertical, 28).readingBackground()
            }
            ForEach(reading.index.rows) { item in
                replyRow(item, page: detail.currentPage)
                    .onAppear { reading.appeared(item.floor, page: detail.currentPage) }
                    .onDisappear { reading.disappeared(item.floor, page: detail.currentPage) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(reading.highlighted == item.id ? Color.biscuit.opacity(0.18) : item.isChild ? Color.pillTrack.opacity(0.28) : Color.surface)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in item.isChild ? 50 : 16 }
                    .listRowSeparatorTint(Color.hairline)
            }
            if detail.totalPages > 1 {
                let page = detail.currentPage
                HStack(spacing: 16) {
                    Button("上一页") { Task { await reading.changePage(page - 1) } }.disabled(page <= 1)
                    Text("\(page) / \(detail.totalPages)").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    Button("下一页") { Task { await reading.changePage(page + 1) } }.disabled(page >= detail.totalPages)
                }
                .buttonStyle(.borderless).disabled(reading.busy)
                .frame(maxWidth: .infinity).padding(.vertical, 16).readingBackground()
            }
        }
    }

    func replyRow(_ item: ReadingRow, page: Int) -> some View {
        let reply = item.reply
        let like = reply.likeAction.flatMap { reading.likes.values[$0.replyID] }
        let count = like?.count ?? reply.likes
        let url = ReadingReference.link(topic: post.id, page: page, reply: reply)
        return ReadingReplyRow(
            reply: reply, reference: item.reference, isChild: item.isChild, childCount: item.childCount, isExpanded: item.isExpanded,
            likeCount: count, isLiked: like?.liked ?? reply.likeAction?.liked ?? false, isLiking: reading.busy,
            onToggleChildren: { reading.toggleThread(item.floor) }, onReply: { replyTo(reply) },
            onLike: reply.likeAction.map { action in { toggleLike(action, count: count) } },
            onEdit: reply.editURL.map { url in { editingReply = ReplyEditTarget(id: reply.id, url: url, floor: reply.floor) } },
            onDelete: reply.deleteForm.map { form in { if !reading.busy { pendingDelete = form } } },
            onTapImage: openImage, shareURL: url, collapsed: reading.index.collapsed.contains(item.floor),
            onToggleBody: { reading.toggleBody(item.floor) }, onFilter: { reading.filter(.author(reply.author)) }, onJump: jump
        )
    }

    @ToolbarContentBuilder var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(showNavTitle ? (detail?.title ?? post.title) : "话题")
                .font(.subheadline.weight(.semibold)).lineLimit(1).frame(maxWidth: 190)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { reader.openWeb(post.url, post: post) } label: { Image(systemName: "safari") }
                .accessibilityLabel("网页版打开")
            Menu {
                Button("重新加载", systemImage: "arrow.clockwise") { reload() }.disabled(reading.busy)
                Button(library.contains(post) ? "取消收藏" : "收藏到本机", systemImage: library.contains(post) ? "bookmark.slash" : "bookmark") {
                    library.toggle(post)
                }
                if uid == nil || detail?.repliesLoginRequired == true {
                    Button("登录查看评论", systemImage: "person.crop.circle") {
                        reader.openWeb(Community.url("/login?redirect=/topic/\(post.id)"), post: post)
                    }
                } else {
                    Button("回复话题", systemImage: "arrowshape.turn.up.left") { activeReply = ReplySheetContext(target: nil) }
                    if detail?.editURL != nil { Button("编辑主题", systemImage: "pencil") { editingTopic = true } }
                    Button("站内收藏/取消", systemImage: "star") { favorite() }.disabled(reading.busy)
                    if let form = detail?.deleteForm {
                        Button("删除主帖", systemImage: "trash", role: .destructive) { pendingDelete = form }.disabled(reading.busy)
                    }
                }
                ShareLink(item: post.url)
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("更多操作")
        }
    }

    var readingMenu: some View {
        Menu {
            Button("帖内搜索", systemImage: "magnifyingglass") { searching = true }
            Button("跳转楼层", systemImage: "number") { floorInput = ""; askingFloor = true }
            Button("回到顶部", systemImage: "arrow.up.to.line") { reading.move(to: "floor-0") }
            Button("到最新回复", systemImage: "arrow.down.to.line") { Task { await reading.latest() } }
            Divider()
            if reading.index.selection != .all {
                Button("全部回复", systemImage: "person.2") { reading.filter(.all) }
            }
            Button("只看楼主", systemImage: "person") { reading.filter(.op) }
            Button("全部展开", systemImage: "arrow.up.and.down.text.horizontal") { reading.showAll(expanded: true) }
            Button("全部折叠", systemImage: "rectangle.compress.vertical") { reading.showAll(expanded: false) }
        } label: {
            Image(systemName: "text.justify").frame(width: 32, height: 36)
        }
        .disabled(reading.busy || detail == nil)
        .accessibilityLabel("阅读选项、搜索与跳转")
    }
}

private extension View {
    func readingBackground(_ highlighted: Bool = false) -> some View {
        listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            .listRowBackground(highlighted ? Color.biscuit.opacity(0.18) : Color.surface)
    }
}

private extension TopicReaderView {
    func open() async {
        guard currentAccount else { return }
        let saved = initialFloor == nil ? ReadingProgress().saved(topic: post.id, uid: uid, incognito: incognito) : nil
        await reading.open(token: reader.refreshToken, floor: initialFloor ?? saved?.floor, hint: saved?.page)
    }

    func saveProgress() {
        guard currentAccount else { return }
        reading.saveProgress(topic: post.id, uid: uid, incognito: incognito)
    }

    func jump(_ floor: Int) { Task { await reading.jump(floor) } }

    func reload() {
        guard !reading.busy, currentAccount else { return }
        Task {
            if detail == nil { await open() }
            else { await reading.refresh(token: reader.refreshToken) }
        }
    }

    func submit(_ action: @escaping () async throws -> Void) {
        guard !reading.busy, currentAccount, uid != nil else { return }
        reading.submitting = true
        Task {
            defer { reading.submitting = false }
            guard currentAccount else { return }
            do { try await action() }
            catch { if currentAccount { reading.notice = Community.friendlyError(error) } }
        }
    }

    func submitVote(_ ballot: TopicBallot, selection: Set<String>, reason: String) {
        guard ballot.topicID == post.id, detail?.activities.contains(where: { $0.ballot == ballot }) == true else { return }
        submit {
            let message: String
            do {
                message = try await ballot.submit(selection: selection, reason: reason)
            } catch {
                if Task.isCancelled { return }
                message = "投票响应中断，请核对投票状态，避免重复提交。"
            }
            guard currentAccount else { return }
            await reading.refresh(token: reader.refreshToken)
            if currentAccount, reading.notice == nil { reading.notice = message }
        }
    }

    func favorite() {
        submit {
            let notice = await ReadingFavorite.submit {
                let tokens = try await AccountSettingsService.loadTopicActions(topicID: post.id)
                guard currentAccount else { throw CancellationError() }
                guard !tokens.favoriteCSRF.isEmpty else { return (false, "未获取到收藏凭证，请确认已登录") }
                return try await AccountSettingsService.toggleFavorite(topicID: post.id, csrf: tokens.favoriteCSRF)
            }
            if currentAccount { reading.notice = notice }
        }
    }

    func performDelete(_ form: DeleteActionForm) {
        submit {
            let (ok, message) = try await TopicActionsService.deleteContent(form: form, topicID: post.id)
            guard currentAccount else { return }
            if ok, form.isTopic {
                reader.refreshToken += 1
                dismiss()
            } else {
                reading.notice = message
                if ok { await reading.refresh(token: reader.refreshToken) }
            }
        }
    }

    func toggleLike(_ action: ReplyLikeAction, count: Int) {
        submit {
            let result = try await TopicActionsService.toggleReplyLike(action: action, topicID: post.id, points: 0)
            guard currentAccount else { return }
            if result.ok { reading.syncLike(result, action: action, count: count) }
            else { reading.notice = result.message }
        }
    }
}
