import SwiftUI
import libxml2

struct DeleteActionForm: Identifiable, Hashable {
    let fields: [String: String]
    let confirmMessage: String
    let quotedCost: Int
    let isTopic: Bool
    let targetID: Int

    func isValid(topicID: Int, targetID: Int) -> Bool {
        topicID > 0 && targetID > 0 && self.targetID == targetID && (!isTopic || targetID == topicID) &&
        fields["topic_id"] == String(topicID) && fields["content_id"] == String(targetID) &&
        fields["content_type"] == (isTopic ? "topic" : "reply") &&
        quotedCost >= 0 && fields["quoted_cost"] == String(quotedCost) &&
        ["_csrf", "operation_key"].allSatisfy { fields[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
    }

    var id: String {
        "\(fields["content_type"] ?? "")-\(fields["content_id"] ?? "")-\(fields["operation_key"] ?? "")"
    }

    var title: String { isTopic ? "删除主帖" : "删除回帖" }

    var displayMessage: String {
        if !confirmMessage.isEmpty { return "\(confirmMessage)\n本次报价为 \(quotedCost) 积分" }
        return quotedCost > 0
            ? "本次删除预计消耗 \(quotedCost) 积分，删除后不可自行恢复，是否确认删除？"
            : "删除后不可自行恢复，是否确认删除？"
    }
}

struct ReplyLikeAction: Hashable {
    let replyID: Int
    let csrf: String
    let liked: Bool
    let tiers: [Int]
}

struct ReplyLikeResult {
    let ok: Bool
    let message: String
    let count: Int?
    let liked: Bool?
}

enum TopicActionsService {
    static func deleteContent(form: DeleteActionForm, topicID: Int) async throws -> (Bool, String) {
        guard form.isValid(topicID: topicID, targetID: form.targetID) else {
            return (false, "无法核对删除对象或积分报价，请刷新页面")
        }
        let fields = form.fields.sorted(by: { $0.key < $1.key }).map { ($0.key, $0.value) }
        let enc = NativeFormEncoding.formURLEncoded(fields)
        let (data, location, status) = try await Community.post(
            Community.url("/sb_limit_edit_time_delete"),
            contentType: enc.contentType,
            body: enc.body,
            referer: Community.url("/topic/\(topicID)")
        )
        if form.isTopic && (200..<400).contains(status) && !location.path.hasPrefix("/topic/\(topicID)") {
            await FeedCache.shared.clear()
            return (true, "主帖已删除")
        }
        let res = NativeHTML.submitResult(
            data,
            status: status,
            defaultSuccess: form.isTopic ? "主帖已删除" : "回帖已删除",
            defaultFailure: "删除失败（HTTP \(status)）"
        )
        if res.0 { await FeedCache.shared.clear() }
        return res
    }

    static func toggleReplyLike(action: ReplyLikeAction, topicID: Int, points: Int = 0) async throws -> ReplyLikeResult {
        let parts = [
            FormField(name: "_csrf", value: action.csrf),
            FormField(name: "donate_reaction_reply_id", value: String(action.replyID)),
            FormField(name: "donate_reaction_points", value: String(max(0, points)))
        ]
        let enc = NativeFormEncoding.multipart(parts)
        let (data, _, status) = try await Community.post(
            Community.url("/donate_reply_reaction"),
            contentType: enc.contentType,
            body: enc.body,
            referer: Community.url("/topic/\(topicID)"),
            ajax: true
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ok = NativeHTML.parseOKFlag(json["ok"]) {
            let count: Int? = {
                if let n = json["count"] as? NSNumber { return max(0, n.intValue) }
                if let s = json["count"] as? String { return Int(s) }
                return nil
            }()
            let liked = NativeHTML.parseOKFlag(json["liked"])
            let msg = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let succeeded = (200..<300).contains(status) && ok
            return ReplyLikeResult(
                ok: succeeded,
                message: msg.isEmpty ? (succeeded ? "操作完成" : "操作失败") : msg,
                count: count,
                liked: liked
            )
        }
        let fb = NativeHTML.submitResult(data, status: status, defaultSuccess: "操作完成", defaultFailure: "操作失败（HTTP \(status)）")
        return ReplyLikeResult(ok: fb.0, message: fb.1, count: nil, liked: nil)
    }
}

struct ContentEditPage {
    let editURL: URL
    let config: TopicComposerConfig
    let original: EditableBody
    let initialForumID: String
    let initialTitle: String
    let initialPrivateReplies: Bool
    let quotedCost: Int?

    var initialBody: String { original.text }
    var isTopic: Bool { editURL.path.hasPrefix("/topic_edit/") }

    func fields(forumID: String, title: String, body: String, privateReplies: Bool, replyOrder: String) -> [String: String] {
        var fields = config.hiddenFields
        for key in ["content_type", "content_id", "quoted_cost", "operation_key"] { fields.removeValue(forKey: key) }
        fields["body"] = original.restoringMarker(in: body)
        if isTopic {
            fields["title"] = title.trimmingCharacters(in: .whitespacesAndNewlines)
            fields["forum_id"] = forumID
            fields["private_replies_enabled"] = privateReplies ? "1" : nil
            if config.replyOrders.contains(where: { $0.value == replyOrder }) { fields["reply_order"] = replyOrder }
        }
        return fields
    }
}

extension TopicActionsService {
    static func parseEdit(_ data: Data, url: URL) -> ContentEditPage {
        let topic = url.path.hasPrefix("/topic_edit/")
        let form = topic ? "//form[.//textarea[@name='body'] and .//input[@name='title']]" : "//form[.//textarea[@name='body'] and .//input[@name='topic_id']]"
        let config: TopicComposerConfig
        if topic {
            config = TopicComposerService.parse(data)
        } else {
            config = TopicComposerConfig(hiddenFields: NativeHTML.hiddenFields(in: data, formXPath: form), forums: [], uploadPath: "/attachment_upload", maxUploadMB: 20)
        }
        var title = ""
        var body = ""
        var forumID = config.forums.first?.value ?? "1"
        var privateReplies = false
        NativeHTML.withXML(data) { context, text in
            if let node = NativeHTML.nodes("\(form)//textarea[@name='body']", in: context).first,
               let raw = xmlNodeGetContent(node) {
                defer { xmlFree(raw) }
                body = String(cString: raw)
            }
            guard topic else { return }
            title = text("\(form)//input[@name='title']/@value", nil)
            let selected = text("\(form)//select[@name='forum_id']/option[@selected]/@value", nil)
            if !selected.isEmpty { forumID = selected }
            privateReplies = !NativeHTML.nodes("\(form)//input[@name='private_replies_enabled' and @checked]", in: context).isEmpty
        }
        let quote = config.hiddenFields["sb_limit_edit_time_quoted_cost"].flatMap(Int.init)
        return ContentEditPage(editURL: url, config: config, original: EditableBody(body), initialForumID: forumID,
                               initialTitle: title, initialPrivateReplies: privateReplies, quotedCost: quote)
    }

    static func loadEdit(url: URL) async throws -> ContentEditPage {
        let (data, location) = try await Community.loadHTML(url)
        guard location.path == url.path, Community.isInternal(location) else { throw URLError(.userAuthenticationRequired) }
        let page = parseEdit(data, url: location)
        guard !page.config.csrf.isEmpty, page.config.hiddenFields["id"] == url.lastPathComponent else {
            throw URLError(.cannotParseResponse)
        }
        return page
    }

    static func saveEdit(page: ContentEditPage, fields: [String: String]) async throws -> (Bool, String) {
        guard let cost = page.quotedCost, cost >= 0 else { return (false, "无法确认编辑费用，请重新加载") }
        let sorted = fields.sorted { $0.key < $1.key }
        let enc = page.isTopic
            ? NativeFormEncoding.multipart(sorted.map { FormField(name: $0.key, value: $0.value) })
            : NativeFormEncoding.formURLEncoded(sorted.map { ($0.key, $0.value) })
        let (data, location, status) = try await Community.post(page.editURL, contentType: enc.contentType, body: enc.body, referer: page.editURL)
        let result = editResult(data, location: location, status: status, topicID: fields[page.isTopic ? "id" : "topic_id"])
        if result.0 { await FeedCache.shared.clear() }
        return result
    }

    static func editResult(_ data: Data, location: URL, status: Int, topicID: String?) -> (Bool, String) {
        let fallback = "未能确认保存结果，请先核对原帖"
        guard (200..<300).contains(status), Community.isInternal(location) else { return (false, "保存失败（HTTP \(status)）") }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], NativeHTML.parseOKFlag(json["ok"]) != nil {
            return NativeHTML.submitResult(data, status: status, defaultSuccess: "已更新", defaultFailure: fallback)
        }
        let feedback = NativeHTML.feedbackMessage(in: data)
        if feedback.isError { return (false, feedback.message) }
        let flash = NativeHTML.flashMessage(in: data)
        if !flash.isEmpty && !NativeHTML.submitResult(data, status: status, defaultSuccess: "已更新").0 { return (false, flash) }
        guard let topicID, location.path == "/topic/\(topicID)" else { return (false, flash.isEmpty ? fallback : flash) }
        return (true, "已更新")
    }
}

struct ContentEditSheet: View {
    let editURL: URL
    var forumID: Int = 1
    var floor: Int = 0
    let onSaved: () -> Void

    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @AppStorage("incognitoMode") private var incognito = false
    @State private var draft = DraftSession()
    @State private var restored = false
    @State private var page: ContentEditPage?
    @State private var selectedForum = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var privateReplies = false
    @State private var replyOrder = ""
    @State private var saving = false
    @State private var uploading = false
    @State private var confirming = false
    @State private var loadError: String?
    @State private var saveError: String?

    private var draftContent: DraftContent {
        DraftContent(title: title, body: bodyText, forumID: selectedForum, privateReplies: privateReplies, replyOrder: replyOrder)
    }

    private var changed: Bool { page != nil && !draft.isOriginal(draftContent) }

    private func restore(_ content: DraftContent) {
        selectedForum = content.forumID
        title = content.title
        bodyText = content.body
        privateReplies = content.privateReplies
        replyOrder = content.replyOrder
        restored = true
    }

    private var canSave: Bool {
        guard let page, changed, !saving, !uploading, let cost = page.quotedCost, cost >= 0,
              draft.matches(userID: reader.account.userID, incognito: incognito), !draft.needsConfirmation,
              !page.isTopic || page.config.forums.contains(where: { $0.value == selectedForum }) else { return false }
        return (!page.isTopic || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
            !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if let page {
                    SharedComposer(text: $bodyText, title: page.isTopic ? $title : nil, uploading: $uploading,
                                   forumID: page.isTopic ? Int(selectedForum) ?? 1 : forumID, config: page.config) {
                        if let cost = page.quotedCost, cost >= 0 {
                            if cost > 0 {
                                Label("免费编辑期已过，保存预计消耗 \(cost) 积分", systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        } else {
                            Label("无法确认编辑费用，请重新打开编辑页", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.red)
                        }
                        if page.isTopic {
                            TopicOptions(config: page.config, forumID: $selectedForum, privateReplies: $privateReplies, replyOrder: $replyOrder)
                        }
                    } footer: { EmptyView() }
                    .disabled(saving || draft.needsConfirmation)
                    .safeAreaInset(edge: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            DraftNotice(session: draft, current: draftContent, apply: restore)
                            if restored {
                                Text("已恢复本地修改，请核对后保存。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if page.isTopic && !page.config.forums.contains(where: { $0.value == selectedForum }) {
                                Text("原版块不可用，请重新选择。")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else if let loadError {
                    ContentUnavailableView {
                        Label("无法加载编辑页", systemImage: "pencil.slash")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ProgressView("正在加载内容…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle(editURL.path.hasPrefix("/topic_edit/") ? "编辑主题" : (floor > 0 ? "编辑回复 #\(floor)" : "编辑回复"))
            .navigationBarTitleDisplayMode(.inline)
            .composerExit(changed: changed, busy: saving || uploading,
                          draftMessage: draft.enabled ? "未提交的修改会保留在草稿箱。" : nil)
            .modifier(DraftLifecycle(session: draft, snapshot: { draftContent }))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if (page?.quotedCost ?? 0) > 0 { confirming = true }
                        else { Task { await save() } }
                    } label: {
                        if saving { ProgressView() } else { Text("保存").fontWeight(.semibold) }
                    }
                    .disabled(!canSave)
                }
            }
            .alert("确认保存修改？", isPresented: $confirming) {
                Button("确认保存") { Task { await save() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本次编辑预计消耗 \(page?.quotedCost ?? 0) 积分。")
            }
            .alert("保存提示", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("确定", role: .cancel) {}
            } message: { Text(saveError ?? "") }
            .task { if page == nil { await load() } }
            .tint(.biscuit)
        }
    }

    @MainActor private func load() async {
        loadError = nil
        let userID = reader.account.userID
        let privateMode = incognito
        do {
            let loaded = try await TopicActionsService.loadEdit(url: editURL)
            try Task.checkCancellation()
            guard userID == reader.account.userID, privateMode == incognito, page == nil else { return }
            selectedForum = loaded.initialForumID
            title = loaded.initialTitle
            bodyText = loaded.initialBody
            privateReplies = loaded.initialPrivateReplies
            replyOrder = loaded.config.initialReplyOrder
            page = loaded
            let id = Int(editURL.lastPathComponent) ?? 0
            let target: DraftTarget = loaded.isTopic ? .editTopic(id) : .editReply(id)
            let context = DraftContext(forumID: forumID, floor: floor)
            if let saved = draft.begin(userID: userID, target: target, context: context, original: draftContent, incognito: incognito) {
                restore(saved)
            }
        } catch {
            if !Task.isCancelled { loadError = Community.friendlyError(error) }
        }
    }

    @MainActor private func save() async {
        guard let page, canSave else { return }
        saving = true
        defer { saving = false }
        draft.flush(draftContent)
        let fields = page.fields(forumID: selectedForum, title: title, body: bodyText, privateReplies: privateReplies, replyOrder: replyOrder)
        do {
            let result = try await TopicActionsService.saveEdit(page: page, fields: fields)
            if result.0 {
                draft.submitted()
                onSaved()
                dismiss()
            } else {
                saveError = result.1
            }
        } catch {
            saveError = Community.friendlyError(error)
        }
    }
}
