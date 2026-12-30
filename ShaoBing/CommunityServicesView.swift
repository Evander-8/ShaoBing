import SwiftUI

struct CommunityActivityView: View {
    let userID: Int
    @Environment(Reader.self) private var reader
    @State private var page: CommunityActivityPage?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if let page {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("社区活跃度")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !page.tier.isEmpty {
                                    StatusChip(text: page.tier, color: .biscuit)
                                }
                            }
                            Text(page.score.isEmpty ? "—" : page.score)
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.biscuit)
                                .monospacedDigit()
                            if !page.statusNote.isEmpty {
                                Text(page.statusNote)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }

                    Section("评分明细（近 30 天）") {
                        ForEach(page.signals) { signal in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(signal.label).font(.subheadline.weight(.medium))
                                    Spacer(minLength: 6)
                                    Text(signal.value).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                ProgressView(value: signal.progress)
                                    .tint(signal.progress >= 1 ? .teal : .biscuit)
                                if !signal.scoreText.isEmpty {
                                    Text(signal.scoreText)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "waveform.path.ecg")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在加载活跃度…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("社区活跃度")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb("/community_activity/\(userID)")
                }
            }
        }
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadActivity(userID: userID)
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private struct DMChromeModifier: ViewModifier {
    let embedded: Bool
    let reader: Reader

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .navigationTitle("我的私信")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("发起/网页", systemImage: "safari") {
                            reader.openWeb("/direct_messages")
                        }
                    }
                }
        }
    }
}

struct DirectMessagesView: View {
    var embedded: Bool = false
    @Environment(Reader.self) private var reader
    @State private var threads: [DirectMessageThread] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false

    var body: some View {
        List {
            ForEach(threads) { thread in
                NavigationLink {
                    DirectMessageChatView(threadURL: thread.url ?? Community.url("/direct_messages"), initialName: thread.name)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Avatar(url: thread.avatar, name: thread.name, tint: .biscuit, size: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(thread.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(thread.time)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            if !thread.preview.isEmpty {
                                Text(thread.preview)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
            }
            if loading && threads.isEmpty {
                ProgressView("正在加载私信…").frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if failed && threads.isEmpty {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "envelope")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            } else if loaded && threads.isEmpty {
                ContentUnavailableView("暂无私信会话", systemImage: "envelope.open", description: Text("点击右上角可在站内搜索用户发起私信"))
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
        .modifier(DMChromeModifier(embedded: embedded, reader: reader))
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let result = try await CommunityServices.loadDirectMessages()
            try Task.checkCancellation()
            threads = result
            loaded = true
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct WalletView: View {
    @Environment(Reader.self) private var reader
    @State private var tab: WalletTab = .recharge
    @State private var page: WalletPage?
    @State private var redeemConfig: WalletRedeemConfig?
    @State private var redeemCode = ""
    @State private var redeeming = false
    @State private var redeemBanner: (String, Bool)?
    @State private var loading = false
    @State private var failed = false

    private static let shopURL = URL(string: "https://catfk.com/shop/linuxsb")!

    var body: some View {
        VStack(spacing: 0) {
            Picker("烧饼视图", selection: $tab) {
                ForEach(WalletTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            List {
                if let page {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("可用余额").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(page.balance)
                                    .font(.system(size: 34, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.biscuit)
                                    .monospacedDigit()
                                Text("烧饼").font(.subheadline).foregroundStyle(.secondary)
                            }
                            if !page.notice.isEmpty {
                                Text(page.notice).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                if tab == .recharge {
                    Section("兑换码充值") {
                        if let redeemBanner {
                            Label(redeemBanner.0, systemImage: redeemBanner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(redeemBanner.1 ? .red : .green)
                                .font(.footnote)
                        }
                        TextField("SB-XXXX-XXXX-XXXX-XXXX", text: $redeemCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.subheadline.monospaced())
                        Button {
                            Task { await performRedeem() }
                        } label: {
                            if redeeming {
                                ProgressView().frame(maxWidth: .infinity)
                            } else {
                                Text("立即兑换").fontWeight(.semibold).frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(redeeming || redeemCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (redeemConfig?.csrf.isEmpty ?? true))
                        Button {
                            reader.openExternal(Self.shopURL)
                        } label: {
                            Label("前往烧饼商店购买兑换码", systemImage: "bag")
                                .foregroundStyle(.primary)
                        }
                    }
                } else {
                    Section(tab.title) {
                        if loading && page == nil {
                            ProgressView("正在加载…").frame(maxWidth: .infinity)
                        } else if failed && page == nil {
                            Button("加载失败，点击重试") { Task { await load() } }
                        } else if let page, !page.items.isEmpty {
                            ForEach(page.items.indices, id: \.self) { idx in
                                Text(page.items[idx]).font(.subheadline)
                            }
                        } else {
                            ContentUnavailableView(
                                tab == .transactions ? "还没有收支记录" : "还没有兑换订单",
                                systemImage: "wallet.pass"
                            )
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await load() }
        }
        .background(Color.surface)
        .navigationTitle("我的烧饼")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb(tab.path)
                }
            }
        }
        .task(id: tab) { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadWallet(tab)
            if tab == .recharge {
                redeemConfig = try? await Slice4Services.loadWalletRedeem()
            }
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    @MainActor private func performRedeem() async {
        guard let cfg = redeemConfig, !cfg.csrf.isEmpty else { return }
        redeeming = true
        defer { redeeming = false }
        let res = (try? await Slice4Services.redeemWalletCode(csrf: cfg.csrf, code: redeemCode)) ?? (false, "兑换失败")
        redeemBanner = (res.1, !res.0)
        if res.0 {
            redeemCode = ""
            await load()
        }
    }
}

struct InviteCenterView: View {
    @Environment(Reader.self) private var reader
    @State private var page: InviteRecordsPage?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        List {
            if let page {
                if !page.stats.isEmpty {
                    Section("邀请统计") {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(page.stats) { stat in
                                VStack(spacing: 4) {
                                    Text(stat.value)
                                        .font(.headline.weight(.bold).monospacedDigit())
                                        .foregroundStyle(Color.biscuit)
                                    Text(stat.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section {
                    NavigationLink {
                        InviteCodesView()
                    } label: {
                        Label("邀请码管理与购买", systemImage: "key")
                            .foregroundStyle(Color.biscuit)
                    }
                }

                Section(page.summary.isEmpty ? "我邀请到的用户" : page.summary) {
                    if page.users.isEmpty {
                        ContentUnavailableView("暂无邀请记录", systemImage: "person.badge.plus")
                    } else {
                        ForEach(page.users) { user in
                            if let url = user.url, url.path.hasPrefix("/user/"), let uid = Int(url.path.dropFirst(6)) {
                                NavigationLink(value: Route.userProfile(uid)) {
                                    inviteUserRow(user)
                                }
                            } else {
                                inviteUserRow(user)
                            }
                        }
                    }
                }
            } else if loading {
                ProgressView("正在加载邀请记录…").frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "person.badge.plus")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
        .navigationTitle("邀请中心")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink("邀请码") { InviteCodesView() }
            }
        }
        .task { await load() }
        .tint(.biscuit)
    }

    private func inviteUserRow(_ user: InvitedUserItem) -> some View {
        HStack(spacing: 12) {
            Avatar(url: user.avatar, name: user.name, tint: .biscuit, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(user.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                    if !user.state.isEmpty {
                        StatusChip(text: user.state, color: .teal)
                    }
                }
                if !user.detail.isEmpty {
                    Text(user.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if !user.reward.isEmpty {
                Text(user.reward).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Color.biscuit)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadInviteRecords()
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct PromotionsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.openURL) private var openURL
    @State private var tab: PromotionTab = .all
    @State private var page: PromotionsPage?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("广告视图", selection: $tab) {
                ForEach(PromotionTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            List {
                if let page {
                    if !page.summary.isEmpty {
                        Section {
                            Text(page.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section(tab.title) {
                        if page.slots.isEmpty {
                            ContentUnavailableView(
                                page.emptyText.isEmpty ? "暂无广告位记录" : page.emptyText,
                                systemImage: "megaphone"
                            )
                        } else {
                            ForEach(page.slots) { slot in
                                Button {
                                    if let url = slot.targetURL {
                                        if Community.isInternal(url) { reader.openWeb(url) } else { reader.openExternal(url) }
                                    } else {
                                        reader.openWeb(tab.path)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(slot.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                            StatusChip(text: slot.isImage ? "图片" : "文字", color: slot.isImage ? .blue : .orange)
                                            if !slot.adText.isEmpty {
                                                Text(slot.adText).font(.caption).foregroundStyle(Color.biscuit).lineLimit(1)
                                            }
                                        }
                                        if !slot.meta.isEmpty {
                                            Text(slot.meta).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                        }
                                    }
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else if loading {
                    ProgressView("正在加载广告位…").frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if failed {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "megaphone")
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await load() }
        }
        .background(Color.surface)
        .navigationTitle("我的广告")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("购买/管理", systemImage: "safari") {
                    reader.openWeb(tab.path)
                }
            }
        }
        .task(id: tab) { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadPromotions(tab)
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct SelfPinRecordsView: View {
    @Environment(Reader.self) private var reader
    @State private var page: SelfPinPage?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        List {
            if let page {
                Section(page.countText.isEmpty ? "置顶订单" : "置顶订单 · \(page.countText)") {
                    if page.items.isEmpty {
                        ContentUnavailableView(
                            page.emptyText.isEmpty ? "暂无置顶订单" : page.emptyText,
                            systemImage: "pin"
                        )
                    } else {
                        ForEach(page.items.indices, id: \.self) { idx in
                            Text(page.items[idx]).font(.subheadline)
                        }
                    }
                }
            } else if loading {
                ProgressView("正在加载…").frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "pin")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
        .navigationTitle("我的置顶")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb("/self_pin_records")
                }
            }
        }
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadSelfPinRecords()
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
