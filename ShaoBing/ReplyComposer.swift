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
    @State private var tokens: TopicActionTokens?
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
            !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !(tokens?.replyCSRF.isEmpty ?? true)
    }

    var body: some View {
        NavigationStack {
            SharedComposer(text: $bodyText, uploading: $uploading, forumID: forumID,
                           config: .attachments(csrf: tokens?.replyCSRF ?? ""), topicAuthor: topicAuthor) {
                if let statusBanner { bannerView(statusBanner) }
                DraftNotice(session: draft, current: DraftContent(body: bodyText)) { bodyText = $0.body }
                targetCard
            } footer: { EmptyView() }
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
                            Text("发送").fontWeight(.semibold)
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
                tokens = try? await AccountSettingsService.loadTopicActions(topicID: topicID)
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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @MainActor private func submit() async {
        guard let tokens, canSend else { return }
        submitting = true
        statusBanner = nil
        defer { submitting = false }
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
        let res = (try? await AccountSettingsService.postReply(topicID: topicID, csrf: tokens.replyCSRF, body: payload)) ?? (false, "回复失败")
        if res.0 {
            draft.submitted()
            onPosted()
            if !res.1.isEmpty && res.1 != "回复已发布" {
                onNotice?(res.1)
            }
            dismiss()
        } else {
            statusBanner = (res.1, true)
        }
    }
}
