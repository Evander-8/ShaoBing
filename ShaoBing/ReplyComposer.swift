import SwiftUI

struct NativeReplySheet: View {
    let topicID: Int
    let topicTitle: String
    var topicAuthor: String = ""
    var forumID: Int = 1
    var replyTarget: TopicReply? = nil
    var onPosted: () -> Void
    var onNotice: ((String) -> Void)? = nil

    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @AppStorage("incognitoMode") private var incognito = false
    @State private var draft = DraftSession()
    @State private var form: ReplyForm?
    @State private var pendingCharge: ReplyForm.Charge?
    @State private var needsVerification = false
    @State private var verification: ReplyVerification?
    @State private var uncertainReply = false
    @State private var webReply: WebReply?
    @State private var webReplySaved = false
    @State private var bodyText = ""
    @State private var submitting = false
    @State private var uploading = false
    @State private var statusBanner: (text: String, isError: Bool)?

    private var targetPreview: String {
        guard let target = replyTarget else { return "" }
        for block in target.blocks {
            switch block {
            case .paragraph(let attr):
                let s = String(attr.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { return s }
            case .quote(let attr):
                let s = String(attr.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { return s }
            case .heading(_, let s):
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            case .code(let s):
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            case .image:
                return "[图片]"
            }
        }
        return ""
    }

    private var canSend: Bool {
        draft.matches(userID: reader.account.userID, incognito: incognito) && !submitting && !uploading &&
            !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && form != nil && !needsVerification && !uncertainReply &&
            (form?.supportsInlineVerification != true || verification?.ready == true)
    }

    var body: some View {
        NavigationStack {
            SharedComposer(text: $bodyText, uploading: $uploading, forumID: forumID,
                           config: .attachments(csrf: form?.csrf ?? ""), topicAuthor: topicAuthor) {
                if needsVerification {
                    Label(ReplyRequest.uncertain.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                } else if let statusBanner {
                    bannerView(statusBanner)
                }
                DraftNotice(session: draft, current: DraftContent(body: bodyText)) { bodyText = $0.body }
                targetCard
            } footer: { EmptyView() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let verification {
                    ZStack {
                        InlineReplyVerification(session: verification)
                            .opacity(verification.ready ? 1 : 0)
                            .allowsHitTesting(verification.ready)
                            .accessibilityHidden(!verification.ready)
                        if let message = verification.failure {
                            HStack {
                                Text(message).font(.footnote)
                                Button("重试") { verification.load() }
                            }
                        } else if !verification.ready {
                            ProgressView("正在加载人机验证…").font(.footnote)
                        }
                    }
                    .frame(height: 92).padding(.horizontal, 14).background(Color.paper)
                }
            }
            .disabled(submitting)
            .composerExit(changed: !bodyText.isEmpty, busy: uploading || submitting,
                          draftMessage: draft.enabled ? "回复会保留为草稿，下次打开同一条回复时自动恢复。" : nil)
            .modifier(DraftLifecycle(session: draft, snapshot: { DraftContent(body: bodyText) }))
            .navigationTitle(replyTarget.map { "回复 #\($0.floor)" } ?? "发表回复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await submit() }
                    } label: {
                        if submitting {
                            ProgressView()
                        } else {
                            Text(form?.requiresHumanVerification == true && form?.supportsInlineVerification == false ? "网页回复" : (form?.charge.map { "投入 \($0.points) 积分" } ?? "发送")).fontWeight(.semibold)
                        }
                    }
                    .disabled(!canSend)
                }
            }
            .onAppear {
                let context = DraftContext(topicTitle: topicTitle, topicAuthor: topicAuthor, forumID: forumID,
                                           floor: replyTarget?.floor ?? 0, replyAuthor: replyTarget?.author ?? "")
                if let saved = draft.begin(userID: reader.account.userID, target: .reply(topicID: topicID, replyID: replyTarget?.id),
                                           context: context, incognito: incognito), bodyText.isEmpty {
                    bodyText = saved.body
                    statusBanner = ("已恢复上次未发送的回复草稿", false)
                }
            }
            .task {
                if form == nil { await reloadForm() }
            }
            .fullScreenCover(item: $webReply, onDismiss: {
                guard webReplySaved, draft.matches(userID: reader.account.userID, incognito: incognito) else { return }
                draft.submitted()
                onPosted()
                dismiss()
            }) { reply in
                BrowserView(destination: Destination(url: reply.url), reply: reply, onReplySaved: {
                    webReplySaved = true
                })
            }
            .alert("确认投入积分并回复？", isPresented: Binding(get: { pendingCharge != nil }, set: { if !$0 { pendingCharge = nil } }), presenting: pendingCharge) { charge in
                Button("投入 \(charge.points) 积分并回复") { Task { await submit(confirmed: charge) } }
                Button("取消", role: .cancel) {}
            } message: { charge in
                Text("剩余 \(charge.remaining) 次。\n\(form?.notice ?? "")\n\(form?.privacy ?? "")")
            }
            .tint(.biscuit)
        }
    }

    private func bannerView(_ banner: (text: String, isError: Bool)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.isError ? .red : .green)
            Text(banner.text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background((banner.isError ? Color.red : Color.green).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let target = replyTarget {
                HStack(spacing: 6) {
                    Text("回复 @\(target.author)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.biscuit)
                    Text("#\(target.floor)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                if !targetPreview.isEmpty {
                    Text(targetPreview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            } else {
                Text(topicTitle)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let form {
                if form.requiresHumanVerification {
                    Label(form.supportsInlineVerification ? "在下方完成人机验证后，点右上角「发送」。" : "此表单需要在原站确认，点「网页回复」继续。", systemImage: "checkmark.shield")
                        .font(.footnote).foregroundStyle(Color.biscuit)
                }
                if let charge = form.charge {
                    Label("聚宝盆 · 每次 \(charge.points) 积分 · 剩余 \(charge.remaining) 次", systemImage: "sparkles")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.biscuit)
                }
                if !form.notice.isEmpty {
                    Text(form.notice).font(.caption).foregroundStyle(.secondary)
                }
                if !form.privacy.isEmpty {
                    Label(form.privacy, systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @MainActor private func reloadForm() async {
        do {
            form = try await AccountSettingsService.loadReplyForm(topicID: topicID)
            if form?.supportsInlineVerification == true, let userID = reader.account.userID,
               draft.matches(userID: userID, incognito: incognito) {
                verification = ReplyVerification(topicID: topicID, userID: userID)
            } else {
                verification = nil
            }
            if form == nil { statusBanner = ("暂时无法确认回复条件，请刷新话题并检查登录状态。", true) }
        } catch {
            if !Task.isCancelled { statusBanner = (Community.friendlyError(error), true) }
        }
    }

    @MainActor private func submit(confirmed: ReplyForm.Charge? = nil) async {
        guard let form, canSend else { return }
        submitting = true
        statusBanner = nil
        defer { submitting = false }
        if form.charge != nil && !form.requiresHumanVerification && confirmed == nil {
            await reloadForm()
            guard statusBanner == nil, let refreshed = self.form,
                  draft.matches(userID: reader.account.userID, incognito: incognito) else { return }
            if let charge = refreshed.charge {
                pendingCharge = charge
            } else {
                statusBanner = ("聚宝盆状态已变化，请核对后按普通回复发送。", false)
            }
            return
        }
        let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: String
        if let target = replyTarget {
            let author = target.author.trimmingCharacters(in: .whitespacesAndNewlines)
            let marker = target.floor > 0 ? " #\(target.floor)" : ""
            let mention = "@\(author)\(marker) "
            payload = trimmed.hasPrefix(mention) ? trimmed : "\(mention)\(trimmed)"
        } else {
            payload = bodyText
        }
        draft.flush(DraftContent(body: bodyText))
        let result: ReplyRequest.Outcome
        if form.supportsInlineVerification {
            guard let verification, reader.account.userID == verification.userID, verification.topicID == topicID else { return }
            result = await verification.send(payload)
        } else if form.requiresHumanVerification {
            guard let userID = reader.account.userID, webReply == nil else { return }
            webReply = WebReply(topicID: topicID, userID: userID, body: payload)
            return
        } else if let request = form.request(body: payload, confirmed: confirmed) {
            result = await request.send()
        } else {
            statusBanner = ("回复条件已变化，请重新确认。", true)
            return
        }
        guard draft.matches(userID: reader.account.userID, incognito: incognito) else { return }
        if result.posted {
            draft.submitted()
            onPosted()
            if !result.message.isEmpty && result.message != "回复已发布" {
                onNotice?(result.message)
            }
            dismiss()
        } else {
            needsVerification = result.needsVerification && !form.supportsInlineVerification
            uncertainReply = result.needsVerification && form.supportsInlineVerification
            statusBanner = (result.message, true)
        }
    }
}
