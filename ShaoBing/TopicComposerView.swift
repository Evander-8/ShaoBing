import SwiftUI

struct TopicComposerView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss

    @State private var config: TopicComposerConfig?
    @State private var loading = false
    @State private var loadError: String?
    @State private var submitting = false
    @State private var uploading = false
    @State private var statusBanner: (text: String, isError: Bool)?
    @State private var confirming = false
    @State private var replyOrder = ""
    @State private var forumID = "1"
    @State private var title = ""
    @State private var bodyText = ""
    @State private var privateReplies = false
    @State private var specialType: TopicSpecialType = .none
    @AppStorage("incognitoMode") private var incognito = false
    @State private var draft = DraftSession()
    var onPublished: ((Post) -> Void)? = nil

    @State private var pollEnabled = false
    @State private var pollAllowMultiple = "0"
    @State private var pollMaxChoices = "2"
    @State private var pollCloseDays = "7"
    @State private var pollAutoReply = "0"
    @State private var pollOptions: [String] = ["", ""]

    @State private var lotteryDrawAt: Date = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @State private var lotteryParticipantTarget = ""
    @State private var lotteryMinReplyChars = "5"
    @State private var lotteryCaptchaRequired = true
    @State private var lotteryPrizes: [LotteryPrizeDraft] = [LotteryPrizeDraft()]

    @State private var jubaopenDays = "1"

    @State private var redPacketType = "discussion"
    @State private var redPacketApprovalCondition = ""
    @State private var redPacketSettlementDays = "3"
    @State private var redPacketCount = "5"
    @State private var redPacketFixedAmount = "50"
    @State private var redPacketTotalAmount = "500"

    @State private var cardName = ""
    @State private var cardCurrency = "points"
    @State private var cardPrice = "50"
    @State private var cardLimit = "1"
    @State private var cardAutoReply = false
    @State private var cardAutoReplyContent = ""
    @State private var cardValues = ""

    private var canSubmit: Bool {
        guard let config, !config.csrf.isEmpty, !submitting, !uploading,
              draft.matches(userID: reader.account.userID, incognito: incognito),
              config.forums.contains(where: { $0.value == forumID }) else { return false }
        if specialType == .lottery {
            guard lotteryDrawAt > Date.now,
                  lotteryDrawAt <= (Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now),
                  !lotteryPrizes.contains(where: { $0.type == "code" && !$0.name.isEmpty && $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }
        }
        if specialType == .virtualCard && cardValues.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasBody = !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasTitle && hasBody
    }

    private var currentForumName: String {
        config?.forums.first(where: { $0.value == forumID })?.label ?? "选择版块"
    }

    var body: some View {
        NavigationStack {
            Group {
                if let config {
                    composerBody(config)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("无法加载发帖表单", systemImage: "square.and.pencil")
                    } description: {
                        Text(reader.account.userID == nil ? "请先登录后发帖" : loadError)
                    } actions: {
                        if reader.account.userID == nil {
                            Button("去登录") {
                                dismiss()
                                reader.openWeb("/login")
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("重试") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    ProgressView("正在加载编辑器…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle("发布新主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        confirming = true
                    } label: {
                        if submitting {
                            ProgressView()
                        } else {
                            Text("发布")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .composerExit(changed: config != nil && (!draft.isOriginal(draftContent) || !cardValues.isEmpty), busy: submitting || uploading,
                          draftMessage: draft.enabled ? "主题和设置会保留在草稿箱，卡密和抽奖兑换码需重新填写。" : nil)
            .modifier(DraftLifecycle(session: draft, snapshot: { draftContent }))
            .tint(.biscuit)
            .task { if config == nil { await load() } }
            .alert("确认发布该主题？", isPresented: $confirming) {
                Button("确认发布") { Task { await submit() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将发布到「\(currentForumName)」（类型：\(specialType.title)\(pollEnabled ? " + 投票" : "")）。")
            }
        }
    }

    private func composerBody(_ config: TopicComposerConfig) -> some View {
        SharedComposer(text: $bodyText, title: $title, uploading: $uploading, forumID: Int(forumID) ?? 1, config: config) {
            if let statusBanner { bannerView(statusBanner) }
            DraftNotice(session: draft, current: draftContent, apply: restore)
            if !config.forums.contains(where: { $0.value == forumID }) {
                Text("原版块不可用，请重新选择。")
                    .font(.footnote).foregroundStyle(.orange)
            }
            TopicOptions(config: config, forumID: $forumID, privateReplies: $privateReplies, replyOrder: $replyOrder)
        } footer: {
            typeCard
            if specialType != .none { specialCard }
            pollCard
        }
        .disabled(submitting)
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
        .padding(.vertical, 10)
        .background((banner.isError ? Color.red : Color.green).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var typeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("帖子类型")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TopicSpecialType.allCases) { item in
                        let selected = specialType == item
                        Button {
                            specialType = item
                        } label: {
                            Label(item.title, systemImage: typeIcon(item))
                                .font(.footnote.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selected ? Color.biscuit : Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func typeIcon(_ item: TopicSpecialType) -> String {
        switch item {
        case .none: "doc.text"
        case .lottery: "gift"
        case .redPacket: "yensign.circle"
        case .virtualCard: "creditcard"
        case .jubaopen: "sparkles"
        }
    }

    @ViewBuilder private var specialCard: some View {
        cardContainer(title: "\(specialType.title)设置") {
            switch specialType {
            case .none:
                EmptyView()
            case .lottery:
                let now = Date.now
                let latest = Calendar.current.date(byAdding: .day, value: 3, to: now) ?? now
                if lotteryDrawAt <= now || lotteryDrawAt > latest {
                    Button("原开奖时间不可用，重新设置为明天") {
                        lotteryDrawAt = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? latest
                    }
                    .font(.subheadline)
                } else {
                    DatePicker("开奖时间", selection: $lotteryDrawAt, in: now...latest)
                        .font(.subheadline)
                }
                Divider()
                fieldRow("目标人数", text: $lotteryParticipantTarget, placeholder: "可选", numeric: true)
                Divider()
                fieldRow("最少回复字数", text: $lotteryMinReplyChars, placeholder: "5", numeric: true)
                Divider()
                Toggle("参与需要验证码", isOn: $lotteryCaptchaRequired)
                    .font(.subheadline)
                ForEach(Array($lotteryPrizes.enumerated()), id: \.element.id) { index, $prize in
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("奖品 \(index + 1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if lotteryPrizes.count > 1 {
                                Button("删除", role: .destructive) {
                                    lotteryPrizes.removeAll { $0.id == prize.id }
                                }
                                .font(.caption)
                            }
                        }
                        fieldRow("名称", text: $prize.name, placeholder: "如：10刀额度兑换券")
                        HStack {
                            Text("类型").font(.subheadline)
                            Spacer()
                            Picker("奖品类型", selection: Binding(get: { prize.type }, set: { type in
                                if prize.type != type && (prize.type == "code" || type == "code") { prize.value = "" }
                                prize.type = type
                            })) {
                                Text("积分").tag("points")
                                Text("烧饼").tag("wallet")
                                Text("兑换码").tag("code")
                                Text("手工发奖").tag("manual")
                            }
                            .labelsHidden()
                        }
                        fieldRow("份数", text: $prize.quantity, placeholder: "1", numeric: true)
                        if prize.type != "manual" {
                            TextField(prize.type == "code" ? "兑换码（每行一个）" : "金额/数量", text: $prize.value, axis: .vertical)
                                .font(.subheadline)
                                .lineLimit(2...5)
                                .padding(10)
                                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    lotteryPrizes.append(LotteryPrizeDraft())
                } label: {
                    Label("添加奖品", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.top, 2)
            case .jubaopen:
                HStack {
                    Text("周期天数").font(.subheadline)
                    Spacer()
                    Picker("周期天数", selection: $jubaopenDays) {
                        Text("1 天").tag("1")
                        Text("2 天").tag("2")
                        Text("3 天").tag("3")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 200)
                }
                Text("发布后按站内规则投入初始积分并自动计算分成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .redPacket:
                Picker("红包类型", selection: $redPacketType) {
                    Text("讨论红包（固定）").tag("discussion")
                    Text("随机红包（活跃）").tag("random")
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("结算期").font(.subheadline)
                    Spacer()
                    Picker("结算期", selection: $redPacketSettlementDays) {
                        ForEach(1...7, id: \.self) { d in
                            Text("\(d) 天").tag("\(d)")
                        }
                    }
                    .labelsHidden()
                }
                Divider()
                fieldRow("红包份数", text: $redPacketCount, placeholder: "5", numeric: true)
                Divider()
                if redPacketType == "discussion" {
                    fieldRow("认可条件", text: $redPacketApprovalCondition, placeholder: "说明认可标准")
                    Divider()
                    fieldRow("单个金额（积分）", text: $redPacketFixedAmount, placeholder: "50", numeric: true)
                } else {
                    fieldRow("红包总额（积分）", text: $redPacketTotalAmount, placeholder: "500", numeric: true)
                }
            case .virtualCard:
                fieldRow("卡片名称", text: $cardName, placeholder: "如：月卡兑换码")
                Divider()
                HStack {
                    Text("兑换币种").font(.subheadline)
                    Spacer()
                    Picker("兑换币种", selection: $cardCurrency) {
                        Text("积分").tag("points")
                        Text("烧饼").tag("wallet")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 160)
                }
                Divider()
                fieldRow("兑换价格", text: $cardPrice, placeholder: "50", numeric: true)
                Divider()
                fieldRow("每人限购", text: $cardLimit, placeholder: "1", numeric: true)
                Divider()
                Toggle("购买成功后自动回帖", isOn: $cardAutoReply)
                    .font(.subheadline)
                if cardAutoReply {
                    TextField("自动回复内容", text: $cardAutoReplyContent, axis: .vertical)
                        .font(.subheadline)
                        .lineLimit(2...4)
                        .padding(10)
                        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("卡密列表（每行一个）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("请输入卡密", text: $cardValues, axis: .vertical)
                        .lineLimit(3...8)
                        .font(.footnote.monospaced())
                        .padding(10)
                        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private var pollCard: some View {
        cardContainer(title: nil) {
            Toggle(isOn: $pollEnabled) {
                Label("附加投票", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.medium))
            }
            if pollEnabled {
                Divider()
                Picker("投票类型", selection: $pollAllowMultiple) {
                    Text("单选投票").tag("0")
                    Text("多选投票").tag("1")
                }
                .pickerStyle(.segmented)
                if pollAllowMultiple == "1" {
                    fieldRow("最多选择项", text: $pollMaxChoices, placeholder: "2", numeric: true)
                    Divider()
                }
                fieldRow("结束天数", text: $pollCloseDays, placeholder: "最长 30 天", numeric: true)
                Divider()
                HStack {
                    Text("投票回帖").font(.subheadline)
                    Spacer()
                    Picker("投票回帖设置", selection: $pollAutoReply) {
                        Text("匿名不回帖").tag("0")
                        Text("自动不公开").tag("1")
                        Text("公开选项").tag("2")
                        Text("公开并说明").tag("3")
                    }
                    .labelsHidden()
                }
                Divider()
                ForEach(pollOptions.indices, id: \.self) { idx in
                    HStack(spacing: 8) {
                        TextField("选项 \(idx + 1)\(idx < 2 ? "（必填）" : "")", text: $pollOptions[idx])
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        if pollOptions.count > 2 {
                            Button(role: .destructive) {
                                pollOptions.remove(at: idx)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                if pollOptions.count < 20 {
                    Button {
                        pollOptions.append("")
                    } label: {
                        Label("添加投票选项", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func cardContainer<Content: View>(title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func fieldRow(_ label: String, text: Binding<String>, placeholder: String, numeric: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
            Spacer(minLength: 12)
            TextField(placeholder, text: text)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
                .keyboardType(numeric ? .numberPad : .default)
        }
    }

    @MainActor private func load() async {
        guard !loading, config == nil else { return }
        loading = true
        loadError = nil
        let userID = reader.account.userID
        let privateMode = incognito
        defer { loading = false }
        do {
            let loaded = try await TopicComposerService.load()
            try Task.checkCancellation()
            guard userID == reader.account.userID, privateMode == incognito else { return }
            config = loaded
            replyOrder = loaded.initialReplyOrder
            if let first = loaded.forums.first, !loaded.forums.contains(where: { $0.value == forumID }) {
                forumID = first.value
            }
            if let saved = draft.begin(userID: userID, target: .newTopic, original: draftContent, incognito: incognito) {
                restore(saved)
            }
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    private static let lotteryDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return fmt
    }()

    @MainActor private func submit() async {
        guard let config, canSubmit else { return }
        submitting = true
        statusBanner = nil
        defer { submitting = false }

        let parts = TopicComposerService.buildParts(
            config: config,
            replyOrder: replyOrder,
            forumID: forumID,
            title: title,
            body: bodyText,
            privateReplies: privateReplies,
            specialType: specialType,
            pollEnabled: pollEnabled,
            pollAllowMultiple: pollAllowMultiple,
            pollMaxChoices: pollMaxChoices,
            pollCloseDays: pollCloseDays,
            pollAutoReply: pollAutoReply,
            pollOptions: pollOptions,
            lotteryDrawAt: Self.lotteryDateFormatter.string(from: lotteryDrawAt),
            lotteryParticipantTarget: lotteryParticipantTarget,
            lotteryMinReplyChars: lotteryMinReplyChars,
            lotteryCaptchaRequired: lotteryCaptchaRequired,
            lotteryPrizes: lotteryPrizes,
            jubaopenDays: jubaopenDays,
            redPacketType: redPacketType,
            redPacketApprovalCondition: redPacketApprovalCondition,
            redPacketSettlementDays: redPacketSettlementDays,
            redPacketCount: redPacketCount,
            redPacketFixedAmount: redPacketFixedAmount,
            redPacketTotalAmount: redPacketTotalAmount,
            cardName: cardName,
            cardCurrency: cardCurrency,
            cardPrice: cardPrice,
            cardLimit: cardLimit,
            cardAutoReply: cardAutoReply,
            cardAutoReplyContent: cardAutoReplyContent,
            cardValues: cardValues
        )

        draft.flush(draftContent)
        do {
            let result = try await TopicComposerService.submit(parts: parts, fallbackTitle: title)
            if result.succeeded, let id = result.topicID {
                draft.submitted()
                await FeedCache.shared.clear()
                reader.refreshToken += 1
                let post = Post(id: id, title: result.topicTitle, author: "", forum: "")
                if let onPublished { onPublished(post) } else { reader.pendingPublishedTopic = post }
                dismiss()
            } else {
                statusBanner = (result.message, true)
            }
        } catch {
            statusBanner = ("发布失败：\(Community.friendlyError(error))", true)
        }
    }

    private var draftContent: DraftContent {
        let options = DraftOptions(
            specialType: specialType.rawValue, pollEnabled: pollEnabled, pollAllowMultiple: pollAllowMultiple,
            pollMaxChoices: pollMaxChoices, pollCloseDays: pollCloseDays, pollAutoReply: pollAutoReply,
            pollOptions: pollOptions, lotteryDrawAt: lotteryDrawAt, lotteryParticipantTarget: lotteryParticipantTarget,
            lotteryMinReplyChars: lotteryMinReplyChars, lotteryCaptchaRequired: lotteryCaptchaRequired,
            lotteryPrizes: lotteryPrizes.map {
                DraftPrize(name: $0.name, type: $0.type, quantity: $0.quantity, value: $0.type == "code" ? "" : $0.value)
            },
            jubaopenDays: jubaopenDays, redPacketType: redPacketType, redPacketApprovalCondition: redPacketApprovalCondition,
            redPacketSettlementDays: redPacketSettlementDays, redPacketCount: redPacketCount,
            redPacketFixedAmount: redPacketFixedAmount, redPacketTotalAmount: redPacketTotalAmount,
            cardName: cardName, cardCurrency: cardCurrency, cardPrice: cardPrice, cardLimit: cardLimit,
            cardAutoReply: cardAutoReply, cardAutoReplyContent: cardAutoReplyContent
        )
        return DraftContent(title: title, body: bodyText, forumID: forumID, privateReplies: privateReplies,
                            replyOrder: replyOrder, options: options)
    }

    private func restore(_ saved: DraftContent) {
        forumID = saved.forumID
        title = saved.title
        bodyText = saved.body
        privateReplies = saved.privateReplies
        replyOrder = saved.replyOrder
        statusBanner = ("已恢复上次未发布的草稿", false)
        guard let options = saved.options else { return }
        specialType = TopicSpecialType(rawValue: options.specialType) ?? .none
        pollEnabled = options.pollEnabled
        pollAllowMultiple = options.pollAllowMultiple
        pollMaxChoices = options.pollMaxChoices
        pollCloseDays = options.pollCloseDays
        pollAutoReply = options.pollAutoReply
        pollOptions = options.pollOptions
        lotteryDrawAt = options.lotteryDrawAt
        lotteryParticipantTarget = options.lotteryParticipantTarget
        lotteryMinReplyChars = options.lotteryMinReplyChars
        lotteryCaptchaRequired = options.lotteryCaptchaRequired
        lotteryPrizes = options.lotteryPrizes.map {
            LotteryPrizeDraft(name: $0.name, type: $0.type, quantity: $0.quantity, value: $0.value)
        }
        jubaopenDays = options.jubaopenDays
        redPacketType = options.redPacketType
        redPacketApprovalCondition = options.redPacketApprovalCondition
        redPacketSettlementDays = options.redPacketSettlementDays
        redPacketCount = options.redPacketCount
        redPacketFixedAmount = options.redPacketFixedAmount
        redPacketTotalAmount = options.redPacketTotalAmount
        cardName = options.cardName
        cardCurrency = options.cardCurrency
        cardPrice = options.cardPrice
        cardLimit = options.cardLimit
        cardAutoReply = options.cardAutoReply
        cardAutoReplyContent = options.cardAutoReplyContent
        if specialType == .virtualCard || lotteryPrizes.contains(where: { $0.type == "code" }) {
            statusBanner = ("草稿已恢复，卡密和抽奖兑换码需重新填写。", false)
        }
    }
}
