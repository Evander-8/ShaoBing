import SwiftUI

struct DraftBoxView: View {
    @Environment(Reader.self) private var reader
    @AppStorage("incognitoMode") private var incognito = false
    @State private var entries: [ComposerDraft] = []
    @State private var editing: ComposerDraft?
    @State private var deleting: ComposerDraft?
    @State private var preview: ComposerDraft?
    @State private var published: Post?
    private let store = DraftStore()

    private var userID: Int? { incognito ? nil : reader.account.userID }

    var body: some View {
        Group {
            if incognito {
                ContentUnavailableView("无痕模式", systemImage: "eye.slash", description: Text("关闭无痕模式后可查看和保存草稿。"))
            } else if let userID, userID > 0 {
                let visible = entries.filter { $0.userID == userID }
                if visible.isEmpty {
                    ContentUnavailableView("暂无草稿", systemImage: "doc.text", description: Text("未提交的主题、回复和修改会自动保存在本机。"))
                } else {
                    List(visible) { entry in
                        Button { editing = entry } label: { row(entry) }
                            .buttonStyle(.plain)
                            .accessibilityHint("继续编辑")
                            .swipeActions(allowsFullSwipe: false) {
                                Button("删除", systemImage: "trash", role: .destructive) { deleting = entry }
                                Button("查看", systemImage: "doc.text") { preview = entry }.tint(.biscuit)
                            }
                            .contextMenu {
                                Button("继续编辑", systemImage: "pencil") { editing = entry }
                                Button("查看原稿", systemImage: "doc.text") { preview = entry }
                                Button("删除", systemImage: "trash", role: .destructive) { deleting = entry }
                            }
                    }
                }
            } else {
                ContentUnavailableView("登录后查看草稿", systemImage: "person.crop.circle")
            }
        }
        .navigationTitle("草稿箱")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onChange(of: userID) {
            editing = nil
            deleting = nil
            preview = nil
            published = nil
            reload()
        }
        .alert("删除这份草稿？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { entry in
            Button("删除", role: .destructive) {
                if entry.userID == userID { _ = store.remove(entry) }
                reload()
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $editing, onDismiss: reload) { entry in
            if entry.userID == userID { editor(entry) }
        }
        .sheet(item: $preview) { entry in
            if entry.userID == userID {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !entry.content.title.isEmpty { Text(entry.content.title).font(.headline) }
                            Text(entry.content.body)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                    }
                    .navigationTitle("草稿原文")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { preview = nil } }
                }
            }
        }
        .navigationDestination(item: $published) { TopicDetailView(post: $0) }
    }

    private func reload() {
        entries = userID.map { store.list(userID: $0) } ?? []
    }

    private func row(_ entry: ComposerDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.label).font(.subheadline.weight(.semibold)).foregroundStyle(Color.biscuit)
                Spacer()
                Text(entry.updatedAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            let title = entry.content.title.isEmpty ? entry.context.topicTitle : entry.content.title
            if !title.isEmpty { Text(title).font(.headline).lineLimit(2) }
            if !entry.content.body.isEmpty {
                Text(entry.content.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func editor(_ entry: ComposerDraft) -> some View {
        let context = entry.context
        switch entry.target {
        case .newTopic:
            TopicComposerView(onPublished: { published = $0 })
        case let .reply(topicID, replyID):
            let reply = replyID.map { id in
                TopicReply(id: id, floor: context.floor, parentFloor: nil, replyRef: "", author: context.replyAuthor,
                           avatar: nil, isOP: false, time: "", blocks: [], likes: 0)
            }
            NativeReplySheet(topicID: topicID, topicTitle: context.topicTitle, topicAuthor: context.topicAuthor,
                             forumID: context.forumID, replyTarget: reply) { reader.refreshToken += 1 }
        case let .editTopic(id):
            ContentEditSheet(editURL: Community.url("/topic_edit/\(id)")) { reader.refreshToken += 1 }
        case let .editReply(id):
            ContentEditSheet(editURL: Community.url("/reply_edit/\(id)"), forumID: context.forumID, floor: context.floor) {
                reader.refreshToken += 1
            }
        }
    }
}

private extension ComposerDraft {
    var label: String {
        switch target {
        case .newTopic: "新主题"
        case let .reply(id, reply): reply == nil ? "回复主题 \(id)" : "回复 @\(context.replyAuthor) #\(context.floor)"
        case let .editTopic(id): "编辑主题 \(id)"
        case let .editReply(id): context.floor > 0 ? "编辑回复 #\(context.floor)" : "编辑回复 \(id)"
        }
    }
}

struct DraftLifecycle: ViewModifier {
    let session: DraftSession
    let snapshot: () -> DraftContent
    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("incognitoMode") private var incognito = false

    func body(content: Content) -> some View {
        content
            .onChange(of: snapshot()) { _, value in session.schedule(value) }
            .onChange(of: phase) { _, phase in if phase != .active { session.flush(snapshot()) } }
            .onChange(of: reader.account.userID) { dismiss() }
            .onChange(of: incognito) { dismiss() }
            .onDisappear { session.flush(snapshot()) }
    }
}

struct DraftNotice: View {
    let session: DraftSession
    let current: DraftContent
    let apply: (DraftContent) -> Void
    @State private var importing = false
    @State private var failed = false

    var body: some View {
        if let warning = session.warning {
            Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
        } else if session.needsConfirmation {
            VStack(alignment: .leading, spacing: 6) {
                Text("原帖已有变动，当前显示最新原文。恢复草稿前请先核对，或到草稿箱查看和删除旧稿。")
                Button("恢复本地草稿") { if let content = session.acceptRecovery() { apply(content) } }
                    .buttonStyle(.bordered)
            }
            .font(.footnote)
        } else if session.hasLegacy && session.isOriginal(current) {
            Button("导入旧版草稿") { importing = true }
                .font(.footnote)
                .alert("确认旧草稿属于当前账号？", isPresented: $importing) {
                    Button("确认导入") {
                        if let content = session.claimLegacy(over: current) { apply(content) } else { failed = true }
                    }
                    Button("取消", role: .cancel) {}
                } message: { Text("旧版本没有记录作者。仅在确认这份草稿由你在本机编写时导入，导入后将归入当前账号。") }
                .alert("无法导入，已保留旧草稿", isPresented: $failed) { Button("确定") {} }
        }
    }
}
