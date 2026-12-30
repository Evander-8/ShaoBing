import SwiftUI

struct LibraryView: View {
    @Environment(Reader.self) private var reader
    @Environment(Library.self) private var library
    @Environment(NotificationMonitor.self) private var notificationMonitor
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var path = NavigationPath()
    @State private var showDirectMessages = false
    @State private var showWallet = false
    @State private var checkinStatus: CheckinStatus?

    private static let shopURL = URL(string: "https://catfk.com/shop/linuxsb")!

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    VStack(spacing: 12) {
                        if case let .signedIn(profile) = reader.account {
                            VStack(spacing: 0) {
                                identity(profile)
                                    .padding(.horizontal, 16)
                                    .padding(.top, 16)
                                    .padding(.bottom, 14)
                                Divider().padding(.horizontal, 16)
                                statistics(profile)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 10)
                            }
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                            layout {
                                Button { path.append(AccountListKind.favorites) } label: {
                                    shortcutCard("我的收藏", "收藏的主题", "bookmark.fill")
                                }
                                Button { showDirectMessages = true } label: {
                                    shortcutCard("我的私信", "站内会话", "envelope.fill")
                                }
                            }
                        } else {
                            Button { reader.openWeb("/login") } label: {
                                HStack(spacing: 14) {
                                    Image("Biscuit").resizable().scaledToFit().frame(width: 52, height: 52)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("站内登录").font(.title3.bold())
                                        Text(reader.checkingAccount ? "正在同步登录状态…" : reader.account == .guest ? "登录后查看回复、发帖和收发私信" : "暂未确认登录状态，下拉重试")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    chevron
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .contentShape(Rectangle())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                }
                if case let .signedIn(profile) = reader.account {
                    participation(profile)
                    accountSections(profile)
                } else {
                    Section("社区服务") {
                        NavigationLink(value: Route.leaderboard) { row("用户榜单", "chart.bar") }
                        NavigationLink { AppsDirectoryView() } label: { row("应用广场", "square.grid.2x2") }
                        NavigationLink { NodesHubView(initialTab: .popular) } label: { row("节点中心", "number") }
                    }
                }
                Section("本机记录") {
                    NavigationLink { DraftBoxView() } label: {
                        row("草稿箱", "doc.text")
                    }
                    NavigationLink { LocalPosts(history: false) } label: {
                        row("离线书签", "bookmark.square", String(library.saved.count))
                    }
                    NavigationLink { LocalPosts(history: true) } label: {
                        row("最近浏览", "clock", String(library.recent.count))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 10, for: .scrollContent)
            .listSectionSpacing(18)
            .environment(\.defaultMinListRowHeight, 48)
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if reader.checkingAccount {
                    ToolbarItem(placement: .topBarLeading) { ProgressView().accessibilityLabel("正在同步账号") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { ReaderSettings() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("阅读设置")
                }
            }
            .tint(.primary)
            .refreshable {
                await reader.refreshAccount(syncWeb: true)
                await loadCheckin()
                await notificationMonitor.check(expectedUserID: reader.account.userID)
            }
            .task {
                if reader.account == .unknown && !reader.checkingAccount { await reader.refreshAccount() }
            }
            .task(id: reader.account.userID) {
                await loadCheckin()
                await notificationMonitor.check(expectedUserID: reader.account.userID)
            }
            .navigationDestination(for: AccountListKind.self) { kind in
                if let id = reader.account.userID {
                    switch kind {
                    case .points: PointsCenterView(userID: id)
                    case .attachments: AttachmentsView(userID: id)
                    case .reviews: SpecialReviewsView(userID: id)
                    case .following: FollowingHubView(userID: id, initialTab: 1)
                    case .followers: FollowingHubView(userID: id, initialTab: 2)
                    case .timeline: FollowingHubView(userID: id, initialTab: 0)
                    case .nodes: NodesHubView(initialTab: .mine)
                    case .notifications: AccountList(kind: .notifications, userID: id, settingsPath: "/user_privacy?tab=notifications")
                    default: AccountList(kind: kind, userID: id)
                    }
                }
            }
            .navigationDestination(isPresented: $showDirectMessages) { DirectMessagesView() }
            .navigationDestination(isPresented: $showWallet) { WalletView() }
            .navigationDestination(for: Route.self) { RouteDestination(route: $0).tint(.biscuit) }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
    }

    private func identity(_ profile: AccountProfile) -> some View {
        Button { path.append(Route.userProfile(profile.id)) } label: {
            HStack(spacing: 14) {
                Avatar(url: profile.avatar, name: profile.name, tint: .biscuit, size: 58)
                    .overlay(Circle().strokeBorder(Color.biscuit.opacity(0.2), lineWidth: 1))
                VStack(alignment: .leading, spacing: 5) {
                    Text(profile.name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("UID \(String(profile.id))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if !profile.group.isEmpty {
                            Text(profile.group)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                    }
                    if !profile.title.isEmpty {
                        HStack(spacing: 4) {
                            Text(profile.title)
                                .lineLimit(1)
                            if !profile.serial.isEmpty {
                                Text(profile.serial)
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(.pink, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.pink)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Spacer(minLength: 4)
                chevron
            }
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder private func statistics(_ profile: AccountProfile) -> some View {
        if typeSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                metricLink("主题", "topics", .topics, profile)
                metricLink("回复", "replies", .replies, profile)
                metricLink("积分", "points", .points, profile)
                metricLink("粉丝", "followers", .followers, profile)
                metricLink("关注", "following", .following, profile)
                Button { showWallet = true } label: { metric("烧饼", profile.stats["wallet"]) }
            }
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    metricLink("主题", "topics", .topics, profile)
                    metricDivider
                    metricLink("回复", "replies", .replies, profile)
                    metricDivider
                    metricLink("积分", "points", .points, profile)
                }
                HStack(spacing: 0) {
                    metricLink("粉丝", "followers", .followers, profile)
                    metricDivider
                    metricLink("关注", "following", .following, profile)
                    metricDivider
                    Button { showWallet = true } label: { metric("烧饼", profile.stats["wallet"]) }
                }
            }
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color(uiColor: .separator).opacity(0.45))
            .frame(width: 0.5, height: 24)
    }

    private func metricLink(_ title: String, _ key: String, _ kind: AccountListKind, _ profile: AccountProfile) -> some View {
        Button { path.append(kind) } label: { metric(title, profile.stats[key]) }
    }

    private func metric(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 3) {
            Text(value ?? "—")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value ?? "暂无数据")")
    }

    private func shortcutCard(_ title: String, _ subtitle: String, _ icon: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.biscuit)
                .frame(width: 34, height: 34)
                .background(Color.biscuit.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    private func participation(_ profile: AccountProfile) -> some View {
        Section("我的参与") {
            listLink(.footprint, "eye", profile.id)
            NavigationLink { AttachmentsView(userID: profile.id) } label: { row("我的附件", "paperclip") }
            NavigationLink { NodesHubView(initialTab: .mine) } label: { row("我的节点", "number") }
            NavigationLink { CommunityActivityView(userID: profile.id) } label: { row("社区活跃度", "waveform.path.ecg") }
            NavigationLink { SpecialReviewsView(userID: profile.id) } label: { row("我的审核", "doc.text.magnifyingglass") }
        }
    }

    @ViewBuilder private func accountSections(_ profile: AccountProfile) -> some View {
        Section("账户") {
            NavigationLink { CheckinView() } label: { row("每日签到", "calendar.badge.checkmark", checkinLabel) }
            NavigationLink { GachaHubView(initialTab: 0) } label: {
                row("称号中心", "medal", profile.title)
            }
            NavigationLink { OrdersView() } label: { row("我的订单", "list.clipboard") }
            NavigationLink { PostSignatureView() } label: { row("我的签名", "signature") }
            NavigationLink { InviteCenterView() } label: { row("邀请中心", "person.badge.plus") }
            listLink(.jubaopen, "tray.full", profile.id)
        }
        Section("创作与推广") {
            NavigationLink { IdentityCenterView() } label: { row("创作认证", "checkmark.seal") }
            listLink(.rewards, "gift", profile.id)
            NavigationLink { SelfPinRecordsView() } label: { row("我的置顶", "pin") }
            NavigationLink { PromotionsView() } label: { row("我的广告", "megaphone") }
        }
        Section("社区服务") {
            NavigationLink(value: Route.leaderboard) { row("用户榜单", "chart.bar") }
            NavigationLink { AppsDirectoryView() } label: { row("应用广场", "square.grid.2x2") }
            Button { reader.openExternal(Self.shopURL) } label: {
                HStack(spacing: 10) {
                    row("烧饼商店", "bag")
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }
        }
        Section("设置与隐私") {
            NavigationLink { AccountProfileSettingsView() } label: { row("个人设置", "person.crop.circle") }
            NavigationLink { BlockListView() } label: { row("屏蔽名单", "person.crop.circle.badge.xmark") }
            NavigationLink { PrivacySettingsView() } label: { row("我的隐私", "lock") }
        }
    }

    private var checkinLabel: String? {
        guard let status = checkinStatus else { return nil }
        if status.checkedInToday {
            return status.streakDays.isEmpty ? "今日已签到" : "已签到 · 连续\(status.streakDays)天"
        }
        return "去签到"
    }

    @MainActor private func loadCheckin() async {
        guard reader.account.userID != nil else {
            checkinStatus = nil
            return
        }
        checkinStatus = try? await Community.loadCheckinStatus()
    }

    private func listLink(_ kind: AccountListKind, _ icon: String, _ id: Int, _ value: String? = nil) -> some View {
        NavigationLink { AccountList(kind: kind, userID: id) } label: { row(kind.rawValue, icon, value) }
    }

    private func webLink(_ title: String, _ icon: String, _ path: String, _ value: String? = nil) -> some View {
        Button { reader.openWeb(path) } label: {
            HStack(spacing: 10) {
                row(title, icon, value)
                chevron
            }.contentShape(Rectangle())
        }
    }

    private func row(_ title: String, _ icon: String, _ value: String? = nil) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
            Text(title).font(.body).foregroundStyle(.primary)
            Spacer(minLength: 4)
            if let value, !value.isEmpty { Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

private struct LocalPosts: View {
    let history: Bool
    @Environment(Library.self) private var library
    @Environment(\.infoDensity) private var density
    @State private var confirming = false

    var body: some View {
        let posts = history ? library.recent : library.saved
        List(posts) { post in
            PostRow(post: post, archived: true)
                .padding(.vertical, max(1, density.accountVerticalPadding - 1))
        }
        .listStyle(.plain)
        .navigationTitle(history ? "最近浏览" : "离线书签")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if posts.isEmpty {
                ContentUnavailableView(history ? "还没有浏览记录" : "还没有离线书签",
                                       systemImage: history ? "clock" : "bookmark",
                                       description: Text(history ? "打开过的帖子会保存在这里" : "在帖子详情或长按列表可保存为本机离线书签，与站内「我的收藏」独立"))
            }
        }
        .toolbar {
            if history && !posts.isEmpty {
                Button("清空") { confirming = true }
                    .alert("清空本机浏览记录？", isPresented: $confirming) {
                        Button("清空记录", role: .destructive) { library.clearHistory() }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
    }
}

struct ReaderSettings: View {
    @Environment(Reader.self) private var reader
    @Environment(Library.self) private var library
    @Environment(NotificationMonitor.self) private var notificationMonitor
    @AppStorage("appAppearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("appTextSize") private var textSizeRaw = AppTextSize.system.rawValue
    @AppStorage("infoDensity") private var densityRaw = ""
    @AppStorage("lightMode") private var lightMode = false
    @AppStorage("compactMode") private var compactMode = false
    @AppStorage("showAvatars") private var showAvatars = true
    @AppStorage("autoLoadPostImages") private var autoLoadPostImages = true
    @AppStorage("hidePins") private var hidePins = false
    @AppStorage("hidePromotions") private var hidePromotions = false
    @AppStorage("incognitoMode") private var incognitoMode = false
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @AppStorage("hidePreviewInBackground") private var hidePreviewInBackground = false
    @State private var showMuted = false
    @State private var showSiteNotif = false
    @State private var showAbout = false
    @State private var clearCache = false

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { AppAppearance(rawValue: appearanceRaw) ?? .system },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    private var textSizeBinding: Binding<AppTextSize> {
        Binding(
            get: { AppTextSize(rawValue: textSizeRaw) ?? .system },
            set: { textSizeRaw = $0.rawValue }
        )
    }

    private var densityBinding: Binding<InfoDensity> {
        Binding(
            get: { InfoDensity.resolve(raw: densityRaw, legacyCompact: compactMode) },
            set: { newValue in
                densityRaw = newValue.rawValue
                compactMode = (newValue == .compact)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("外观", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                Picker("文字大小", selection: textSizeBinding) {
                    ForEach(AppTextSize.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                Picker("信息密度", selection: densityBinding) {
                    ForEach(InfoDensity.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
            } header: {
                Text("外观与排版")
            } footer: {
                Text("外观与文字大小默认跟随系统；信息密度会调整列表间距、字级、头像大小与摘要行数。")
            }
            Section {
                Toggle("显示头像", isOn: $showAvatars)
                Toggle("默认加载帖子图片", isOn: $autoLoadPostImages)
            } header: {
                Text("显示与图片")
            } footer: {
                Text("关闭后改用文字头像，帖子图片需点击加载；开启省电模式时自动加载会暂停。")
            }
            Section {
                Toggle("新通知本地弹窗提醒", isOn: Bindable(notificationMonitor).localAlertsEnabled)
                if notificationMonitor.localAlertsEnabled {
                    Picker("弹窗内容", selection: Bindable(notificationMonitor).previewMode) {
                        ForEach(NotificationPreviewMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                }
                Picker("前台检查频率", selection: Bindable(notificationMonitor).pollInterval) {
                    ForEach(NotificationPollInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                }
                if reader.account.userID != nil {
                    Button {
                        showSiteNotif = true
                    } label: {
                        HStack {
                            Text("站内通知类型")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("通知提醒")
            } footer: {
                if notificationMonitor.permissionDenied {
                    Text("系统通知权限已关闭，请前往「系统设置 → 烧饼社区 → 通知」开启。应用内红点角标不受影响。")
                } else if notificationMonitor.previewMode == .showContent && notificationMonitor.localAlertsEnabled {
                    Text("检测到新通知时会拉取通知列表以展示具体内容，原站网页端会同时将其标为已读；App 内仍会保留未读角标，直到你打开「通知」才清零。切到后台后会请求 iOS 后台刷新尽力提醒（触发时机由系统调度）。")
                } else {
                    Text("仅按未读数提醒并完整保留原站未读状态。前台每 \(notificationMonitor.pollInterval.rawValue) 秒检查一次，切后台后请求 iOS 后台刷新尽力提醒（触发时机由系统调度，省电模式下暂停）。")
                }
            }
            .task { await notificationMonitor.refreshAuthorizationStatus() }
            QuietHoursSettings()
            Section {
                Toggle("始终开启省电模式", isOn: $lightMode)
            } header: {
                Text("性能与省电")
            } footer: {
                Text("开启后暂停自动刷新、自动翻页、通知定时轮询、后台刷新、图片预取以及头像和图片自动加载；低电量、设备升温或低数据模式下也会自动收紧媒体加载。")
            }
            Section {
                NavigationLink {
                    MediaStorageView()
                } label: {
                    LabeledContent("图片与表情缓存", value: "分类管理")
                }
            } header: {
                Text("存储空间")
            } footer: {
                Text("头像、表情和正文图片分开统计、独立限额，可单独清理。收到内存警告时仅释放内存缓存，保留本地磁盘缓存。")
            }
            Section {
                Toggle("无痕浏览模式", isOn: $incognitoMode)
                Toggle("面容 ID / 密码应用锁", isOn: $appLockEnabled)
                Toggle("切到后台时隐藏页面预览", isOn: $hidePreviewInBackground)
            } header: {
                Text("隐私保护")
            } footer: {
                Text("无痕模式下不记录浏览历史、搜索记录、阅读进度和草稿；本机记录按登录账号隔离。")
            }
            Section("列表过滤") {
                Toggle("隐藏置顶", isOn: $hidePins)
                Toggle("隐藏推广标记帖", isOn: $hidePromotions)
                Button { showMuted = true } label: {
                    LabeledContent("关键词屏蔽", value: "\(library.mutedKeywords.count) 项")
                }
            }
            Section("本机记录") {
                LabeledContent("已读话题", value: String(library.readIDs.count))
                Button("清除已读标记与缓存", role: .destructive) { clearCache = true }
                    .alert("清除所有已读标记与图片缓存？", isPresented: $clearCache) {
                        Button("确认清除", role: .destructive) {
                            library.clearReadMarks()
                            Task {
                                await AvatarStore.shared.clear()
                                await PostImageStore.shared.clear()
                                await FeedCache.shared.clear()
                            }
                        }
                        Button("取消", role: .cancel) {}
                    }
            }
            Section {
                Button { showAbout = true } label: {
                    HStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                            Text("关于")
                                .foregroundStyle(.primary)
                        }
                        Spacer(minLength: 8)
                        Text(AboutSheet.shortVersion)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("阅读设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showMuted) { MutedKeywordsSheet() }
        .sheet(isPresented: $showSiteNotif) { SiteNotificationSettingsSheet() }
        .sheet(isPresented: $showAbout) { AboutSheet() }
        .tint(.biscuit)
    }
}

private struct SiteNotificationSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page: NotificationSettingsPage?
    @State private var loading = false
    @State private var saving = false
    @State private var failed = false
    @State private var banner: (String, Bool)?

    var body: some View {
        NavigationStack {
            Group {
                if let n = page {
                    Form {
                        if let banner {
                            Section {
                                Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(banner.1 ? .red : .green)
                            }
                        }
                        Section {
                            ForEach(n.items.indices, id: \.self) { idx in
                                Toggle(n.items[idx].label, isOn: Binding(
                                    get: { page?.items[idx].enabled ?? true },
                                    set: { page?.items[idx].enabled = $0 }
                                ))
                            }
                        } footer: {
                            Text("同步原站「通知设置」。关闭某类后，原站不再生成该类未读通知，本机角标与弹窗也会同步减少。")
                        }
                    }
                } else if failed {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "bell.slash")
                    } actions: {
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ProgressView("正在读取站内通知设置…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle("站内通知类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving {
                            ProgressView()
                        } else {
                            Text("保存").fontWeight(.semibold)
                        }
                    }
                    .disabled(page == nil || saving)
                }
            }
            .task { await load() }
            .tint(.biscuit)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        banner = nil
        defer { loading = false }
        do {
            page = try await AccountSettingsService.loadNotificationSettings()
        } catch {
            failed = true
        }
    }

    @MainActor private func save() async {
        guard let n = page else { return }
        saving = true
        banner = nil
        defer { saving = false }
        let res = (try? await AccountSettingsService.saveNotificationSettings(csrf: n.csrf, items: n.items)) ?? (false, "保存失败")
        banner = (res.1, !res.0)
    }
}

private struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Reader.self) private var reader

    static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var versionText: String {
        "版本 \(shortVersion) (\(buildNumber))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        Image("Biscuit")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 66, height: 66)
                            .padding(9)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .overlay(Circle().stroke(Color.hairline, lineWidth: 0.5))

                        VStack(spacing: 3) {
                            Text("LINUX SB")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text("人人都有饼吃的 AI 社区")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(Self.versionText)
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    NavigationLink {
                        LicensesView()
                    } label: {
                        Label("开源许可", systemImage: "doc.text")
                            .foregroundStyle(.primary)
                    }
                    NavigationLink {
                        PrivacyNoticeView()
                    } label: {
                        Label("隐私说明", systemImage: "hand.raised")
                            .foregroundStyle(.primary)
                    }
                    Button {
                        dismiss()
                        reader.openExternal(Community.home)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "globe")
                                .foregroundStyle(.secondary)
                            Text("访问社区网站")
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("关于 烧饼社区")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }
            }
        }
        .presentationDetents([.fraction(0.6), .large])
        .presentationDragIndicator(.visible)
        .tint(.biscuit)
    }
}

private struct LicensesView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("libxml2")
                        .font(.headline)
                    Text("MIT License · 系统内置 HTML/XML 解析库")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Copyright (C) 1998-2012 Daniel Veillard. All Rights Reserved.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
            } header: {
                Text("开源组件")
            } footer: {
                Text("本应用仅依赖 Apple 系统框架（SwiftUI、WebKit、Network、ImageIO、SafariServices、Photos）与系统内置 libxml2，未集成任何第三方依赖包。")
            }
        }
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyNoticeView: View {
    var body: some View {
        List {
            Section("本机数据") {
                LabeledContent("阅读偏好与排版", value: "仅存本机")
                LabeledContent("已读记录与本地收藏", value: "仅存本机")
                LabeledContent("图片与列表缓存", value: "临时内存缓存")
            }
            Section {
                Text("登录会话 Cookie 由系统 WebKit 与网络会话管理，仅用于直接访问 linux.sb 社区接口。本应用不包含任何统计上报或广告追踪代码。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("如需管理站内个人资料可见性与私信权限，请前往「我的 → 我的隐私」；通知偏好已整合至「阅读设置」。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } header: {
                Text("联网与隐私")
            }
        }
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }
}
