import SwiftUI
import Network
import LocalAuthentication

extension Color {
    static let biscuit = Color(red: 0.96, green: 0.36, blue: 0.09)
    static let unreadDot = Color(red: 0.08, green: 0.49, blue: 0.98)
    static let paper = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .systemBackground)
    static let pillTrack = Color(uiColor: .secondarySystemBackground)
    static let hairline = Color(uiColor: .separator).opacity(0.42)
}

enum Route: Hashable {
    case topic(Post)
    case forum(Forum)
    case node(NodeTag)
    case feed(title: String, path: String)
    case leaderboard
    case appsDirectory
    case nodesHub(NodeTabKind)
    case userProfile(Int)
    case search(SearchScope)
    case dmThread(url: URL, name: String)
}

struct Destination: Identifiable {
    let id = UUID()
    let url: URL
    var post: Post? = nil
}

@Observable final class Reader {
    var destination: Destination?
    var externalURL: IdentifiableURL?
    var showingComposer = false
    var pendingPublishedTopic: Post?
    var newlyPublishedTopic: Post?
    var refreshToken = 0
    var authExpiredAlert = false
    private(set) var account = AccountState.unknown
    private(set) var accountRevision = 0
    private(set) var checkingAccount = false
    private var checkID = 0

    func acceptAccount(_ state: AccountState) {
        guard state != .unknown, !checkingAccount else { return }
        if case .signedIn = account, state == .guest {
            authExpiredAlert = true
        }
        if account != .unknown && account.userID != state.userID {
            accountRevision += 1
        }
        account = state
    }

    @MainActor func refreshAccount(syncWeb: Bool = false, checkAccount: Bool = true, explicitLogout: Bool = false) async {
        checkID += 1
        let requestID = checkID
        checkingAccount = true
        defer { if requestID == checkID { checkingAccount = false } }
        if syncWeb {
            let changed = await Community.syncCookiesFromWebKit()
            guard requestID == checkID, changed || checkAccount else { return }
            await FeedCache.shared.clear()
        }
        let state = (try? await FeedCache.shared.page(Community.home))?.account ?? .unknown
        guard requestID == checkID, !Task.isCancelled else { return }
        if !explicitLogout, case .signedIn = account, state == .guest {
            authExpiredAlert = true
        }
        if state.userID != account.userID && (syncWeb || account != .unknown) {
            accountRevision += 1
        }
        account = state
    }

    func openWeb(_ path: String) {
        destination = Destination(url: Community.url(path))
    }

    func openWeb(_ url: URL, post: Post? = nil) {
        destination = Destination(url: url, post: post)
    }

    func openExternal(_ url: URL) {
        externalURL = IdentifiableURL(url: url)
    }

    @MainActor func webClosed(checkAccount: Bool) async {
        await refreshAccount(syncWeb: true, checkAccount: checkAccount)
        refreshToken += 1
    }
}

extension EnvironmentValues {
    @Entry var conservePower = false
    @Entry var loadAvatars = false
    @Entry var autoLoadPostImages = false
    @Entry var infoDensity = InfoDensity.standard
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppTextSize: String, CaseIterable, Identifiable {
    case system
    case small
    case medium
    case large
    case xLarge
    case xxLarge

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .small: "偏小"
        case .medium: "标准"
        case .large: "偏大"
        case .xLarge: "大"
        case .xxLarge: "特大"
        }
    }

    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .system: nil
        case .small: .medium
        case .medium: .large
        case .large: .xLarge
        case .xLarge: .xxLarge
        case .xxLarge: .xxxLarge
        }
    }
}

enum InfoDensity: String, CaseIterable, Identifiable {
    case compact
    case standard
    case comfortable

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: "紧凑"
        case .standard: "标准"
        case .comfortable: "宽松"
        }
    }

    var pinVerticalInset: CGFloat {
        switch self {
        case .compact: 8
        case .standard: 10
        case .comfortable: 14
        }
    }

    var rowVerticalInset: CGFloat {
        switch self {
        case .compact: 8
        case .standard: 11
        case .comfortable: 15
        }
    }

    var rowSpacing: CGFloat {
        switch self {
        case .compact: 5
        case .standard: 6.5
        case .comfortable: 9
        }
    }

    var avatarSize: CGFloat {
        switch self {
        case .compact: 16
        case .standard: 18
        case .comfortable: 21
        }
    }

    var maxTitleLines: Int {
        switch self {
        case .compact: 2
        case .standard: 2
        case .comfortable: 3
        }
    }

    var maxSubtitleLines: Int {
        switch self {
        case .compact: 2
        case .standard: 4
        case .comfortable: 6
        }
    }

    var accountVerticalPadding: CGFloat {
        switch self {
        case .compact: 2
        case .standard: 5
        case .comfortable: 8
        }
    }

    var maxStatusTags: Int {
        switch self {
        case .compact: 1
        case .standard: 2
        case .comfortable: 3
        }
    }

    static func resolve(raw: String, legacyCompact: Bool) -> InfoDensity {
        if let value = InfoDensity(rawValue: raw) {
            return value
        }
        return legacyCompact ? .compact : .standard
    }
}

private struct OptionalDynamicTypeSize: ViewModifier {
    let size: DynamicTypeSize?

    @ViewBuilder func body(content: Content) -> some View {
        if let size {
            content.dynamicTypeSize(size)
        } else {
            content
        }
    }
}

private struct DisplayPolicy: ViewModifier {
    @AppStorage("appAppearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("appTextSize") private var textSizeRaw = AppTextSize.system.rawValue
    @AppStorage("infoDensity") private var densityRaw = ""
    @AppStorage("compactMode") private var compactMode = false

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private var textSize: AppTextSize {
        AppTextSize(rawValue: textSizeRaw) ?? .system
    }

    private var density: InfoDensity {
        InfoDensity.resolve(raw: densityRaw, legacyCompact: compactMode)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.infoDensity, density)
            .preferredColorScheme(appearance.colorScheme)
            .modifier(OptionalDynamicTypeSize(size: textSize.dynamicTypeSize))
            .onAppear { applyInterfaceStyle(appearance.interfaceStyle) }
            .onChange(of: appearanceRaw) { _, _ in
                applyInterfaceStyle(appearance.interfaceStyle)
            }
    }

    private func applyInterfaceStyle(_ style: UIUserInterfaceStyle) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

struct PowerPolicy: ViewModifier {
    @AppStorage("lightMode") private var lightMode = false
    @AppStorage("showAvatars") private var showAvatars = true
    @AppStorage("autoLoadPostImages") private var autoLoadPostImages = true
    @Environment(\.scenePhase) private var phase
    @State private var automatic = shouldConserve
    @State private var networkAllowsImages = false

    @MainActor static var isConserving: Bool {
        UserDefaults.standard.bool(forKey: "lightMode") || shouldConserve
    }

    private static var shouldConserve: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState != .nominal
    }

    func body(content: Content) -> some View {
        let allowAutoMedia = !lightMode && !automatic && phase != .background
        let monitorImages = allowAutoMedia && (showAvatars || autoLoadPostImages)
        content
            .environment(\.conservePower, lightMode || automatic)
            .environment(\.loadAvatars, allowAutoMedia && showAvatars && networkAllowsImages)
            .environment(\.autoLoadPostImages, allowAutoMedia && autoLoadPostImages && networkAllowsImages)
            .task(id: monitorImages) {
                networkAllowsImages = false
                guard monitorImages else { return }
                let monitor = NWPathMonitor()
                defer { monitor.cancel() }
                for await path in monitor {
                    guard !Task.isCancelled else { return }
                    networkAllowsImages = path.status == .satisfied && !path.isConstrained
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                automatic = Self.shouldConserve
            }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                automatic = Self.shouldConserve
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Task {
                    await AvatarStore.shared.clearMemory()
                    await PostImageStore.shared.clearMemory()
                    await FeedCache.shared.clear()
                }
            }
            .onChange(of: phase) { _, newPhase in
                if newPhase == .active { automatic = Self.shouldConserve }
            }
    }
}

private struct AppPrivacyGuard: ViewModifier {
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @AppStorage("hidePreviewInBackground") private var hidePreviewInBackground = false
    @Environment(\.scenePhase) private var phase
    @State private var locked = UserDefaults.standard.bool(forKey: "appLockEnabled")
    @State private var authenticating = false
    @State private var authError = ""

    func body(content: Content) -> some View {
        let showShield = locked || (hidePreviewInBackground && phase != .active)
        ZStack {
            content
                .accessibilityHidden(showShield)
            if showShield {
                ZStack {
                    Color.paper.ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: locked ? "lock.shield.fill" : "eye.slash.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(Color.biscuit)
                        Text(locked ? "烧饼社区已锁定" : "烧饼社区")
                            .font(.title3.weight(.semibold))
                        if locked {
                            if !authError.isEmpty {
                                Text(authError)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 32)
                            }
                            Button("解锁") {
                                Task { await unlock() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(authenticating)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: appLockEnabled) { _, enabled in
            if !enabled {
                locked = false
                authError = ""
            }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background && appLockEnabled {
                locked = true
                authError = ""
            } else if newPhase == .active && locked && !authenticating {
                Task { await unlock() }
            }
        }
        .task {
            if locked && phase == .active {
                await unlock()
            }
        }
    }

    @MainActor private func unlock() async {
        guard !authenticating, locked else { return }
        authenticating = true
        authError = ""
        defer { authenticating = false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            locked = false
            appLockEnabled = false
            return
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁烧饼社区以继续浏览")
            if ok { locked = false }
        } catch {
            authError = "验证未通过，请点击解锁重试"
        }
    }
}

@main struct ShaoBingApp: App {
    @UIApplicationDelegateAdaptor(AppNotificationDelegate.self) private var appDelegate
    @State private var library = Library()
    @State private var reader = Reader()
    @State private var notificationMonitor = NotificationMonitor.shared
    @State private var selectedTab = 0

    init() {
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = .systemBackground
        tabAppearance.shadowColor = UIColor.separator.withAlphaComponent(0.35)
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    var body: some Scene {
        WindowGroup {
            if NSClassFromString("XCTestCase") == nil {
                application
            }
        }
    }

    private var application: some View {
            TabView(selection: $selectedTab) {
                HomeView()
                    .tag(0)
                    .tabItem { Label("话题", systemImage: "text.bubble.fill") }
                DirectoryView()
                    .tag(1)
                    .tabItem { Label("目录", systemImage: "square.grid.2x2.fill") }
                SearchTabView()
                    .tag(2)
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                NotificationsTabView()
                    .tag(3)
                    .badge(notificationMonitor.unreadCount)
                    .tabItem { Label("通知", systemImage: "bell.fill") }
                LibraryView()
                    .tag(4)
                    .tabItem { Label("我的", systemImage: "person.fill") }
            }
            .fullScreenCover(item: $reader.destination) { destination in
                BrowserView(destination: destination)
            }
            .fullScreenCover(isPresented: $reader.showingComposer, onDismiss: {
                if let post = reader.pendingPublishedTopic {
                    reader.pendingPublishedTopic = nil
                    reader.newlyPublishedTopic = post
                }
            }) {
                TopicComposerView()
            }
            .sheet(item: $reader.externalURL) { item in
                InAppSafariView(url: item.url).ignoresSafeArea()
            }
            .modifier(NotificationPollingModifier(reader: reader, monitor: notificationMonitor, selectedTab: $selectedTab))
            .modifier(PowerPolicy())
            .modifier(DisplayPolicy())
            .modifier(AppPrivacyGuard())
            .onChange(of: reader.account.userID, initial: true) { _, uid in
                library.selectAccount(uid)
            }
            .alert("登录已过期", isPresented: $reader.authExpiredAlert) {
                Button("重新登录") { reader.openWeb("/login") }
                Button("稍后", role: .cancel) {}
            } message: {
                Text("当前账号的登录状态已失效，请重新登录以继续发帖、回复和查看私信。")
            }
            .environment(reader)
            .environment(library)
            .environment(notificationMonitor)
            .tint(.biscuit)
    }
}

private struct NotificationPollingModifier: ViewModifier {
    let reader: Reader
    let monitor: NotificationMonitor
    @Binding var selectedTab: Int
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var conservePower

    func body(content: Content) -> some View {
        content
            .task(id: "\(reader.account.userID ?? 0)-\(phase == .active)-\(conservePower)-\(monitor.pollInterval.rawValue)") {
                guard phase == .active else { return }
                await monitor.check(expectedUserID: reader.account.userID, allowPrompt: reader.account.userID != nil)
                guard !conservePower, reader.account.userID != nil else { return }
                let interval = monitor.pollInterval.rawValue
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled else { break }
                    await monitor.check(expectedUserID: reader.account.userID)
                }
            }
            .onChange(of: phase) { _, newPhase in
                if newPhase == .background, reader.account.userID != nil, !conservePower {
                    AppNotificationDelegate.scheduleBackgroundRefresh()
                }
            }
            .onChange(of: monitor.openNotificationsRequested) { _, requested in
                if requested {
                    selectedTab = 3
                }
            }
    }
}

struct HomeView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.conservePower) private var conservePower
    @AppStorage("lightMode") private var lightMode = false
    @AppStorage("infoDensity") private var densityRaw = ""
    @AppStorage("compactMode") private var compactMode = false
    @AppStorage("hidePromotions") private var hidePromotions = false
    @AppStorage("hidePins") private var hidePins = false
    @State private var selected = 0
    @State private var showMutedSheet = false

    private var densityBinding: Binding<InfoDensity> {
        Binding(
            get: { InfoDensity.resolve(raw: densityRaw, legacyCompact: compactMode) },
            set: { newValue in
                densityRaw = newValue.rawValue
                compactMode = (newValue == .compact)
            }
        )
    }

    private let feeds = [
        ("新评论", "/"),
        ("新帖子", "/index.php?sort=post"),
        ("热议", "/hot_discussions"),
        ("精华", "/topic_featured"),
        ("优选", "/resource_vote_ranking")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Menu {
                        Section(conservePower ? "省电中 · 手动翻页、暂停自动刷新" : "低电量或升温时自动省电") {
                            Toggle("始终开启省电模式", isOn: $lightMode)
                            Picker("信息密度", selection: densityBinding) {
                                ForEach(InfoDensity.allCases) { option in
                                    Text(option.label).tag(option)
                                }
                            }
                        }
                        Section("列表过滤") {
                            Toggle("隐藏置顶", isOn: $hidePins)
                            Toggle("隐藏推广标记帖", isOn: $hidePromotions)
                            Button("管理关键词屏蔽", systemImage: "eye.slash") { showMutedSheet = true }
                        }
                        Section("社区操作") {
                            Button("社区网站", systemImage: "safari") { reader.openWeb("/") }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(Color.pillTrack, in: Circle())
                    }
                    .accessibilityLabel("菜单与设置")

                    Spacer()

                    HStack(spacing: 6) {
                        Image("Biscuit").resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                        Text("烧饼社区").font(.headline.weight(.bold))
                    }

                    Spacer()

                    Button {
                        if reader.account.userID == nil {
                            reader.openWeb("/login")
                        } else {
                            reader.showingComposer = true
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(Color.pillTrack, in: Circle())
                    }
                    .accessibilityLabel("发布新主题")
                }
                .foregroundStyle(.primary)
                .tint(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)

                PillSegmentBar(items: feeds.map(\.0), selection: $selected)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)

                FeedView(path: feeds[selected].1)
                    .id(selected)
            }
            .background(Color.surface)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                RouteDestination(route: route)
            }
            .navigationDestination(item: Binding(get: { reader.newlyPublishedTopic }, set: { reader.newlyPublishedTopic = $0 })) { post in
                TopicDetailView(post: post)
            }
            .sheet(isPresented: $showMutedSheet) {
                MutedKeywordsSheet()
            }
        }
    }
}

struct PillSegmentBar: View {
    let items: [String]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                let active = selection == index
                Button {
                    selection = index
                } label: {
                    Text(items[index])
                        .font(.system(size: 13.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if active {
                                Capsule().fill(Color.surface)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.pillTrack, in: Capsule())
    }
}

struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .topic(let post):
            TopicDetailView(post: post)
        case .forum(let forum):
            FeedView(path: "/forum/\(forum.id)")
                .navigationTitle(forum.title)
                .navigationBarTitleDisplayMode(.inline)
        case .node(let node):
            FeedView(path: "/node/\(node.id)")
                .navigationTitle(node.name)
                .navigationBarTitleDisplayMode(.inline)
        case .feed(let title, let path):
            FeedView(path: path)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        case .leaderboard:
            LeaderboardView()
        case .appsDirectory:
            AppsDirectoryView()
        case .nodesHub(let tab):
            NodesHubView(initialTab: tab)
        case .userProfile(let id):
            UserProfileView(userID: id)
        case .search(let scope):
            NativeSearchView(initialScope: scope)
        case .dmThread(let url, let name):
            DirectMessageChatView(threadURL: url, initialName: name)
        }
    }
}

struct Forum: Identifiable, Hashable {
    let id: Int
    let title: String
    let subtitle: String
    let icon: String
    let color: Color

    static let all = [
        Forum(id: 4, title: "技术交流", subtitle: "开发、调试、AI 模型与工程实践", icon: "chevron.left.forwardslash.chevron.right", color: .blue),
        Forum(id: 3, title: "资源分享", subtitle: "开源工具、效率软件、教程与文档", icon: "shippingbox.fill", color: .teal),
        Forum(id: 2, title: "福利放送", subtitle: "限免资源、测试额度与社区福利", icon: "gift.fill", color: .pink),
        Forum(id: 5, title: "求助问答", subtitle: "配置疑难、工具选型与经验交流", icon: "questionmark.bubble.fill", color: .indigo),
        Forum(id: 7, title: "深度思考", subtitle: "AI 前沿、长文观点与深度讨论", icon: "brain.head.profile", color: .mint),
        Forum(id: 1, title: "错误地方", subtitle: "综合闲聊、吐槽日常与热门话题", icon: "bubble.left.and.bubble.right.fill", color: .biscuit),
        Forum(id: 8, title: "我要推广", subtitle: "自荐项目、服务推广与商业信息", icon: "megaphone.fill", color: .purple),
        Forum(id: 10, title: "大禹治水", subtitle: "水帖分区与轻松灌水", icon: "drop.fill", color: .cyan),
        Forum(id: 9, title: "社区公告", subtitle: "版本更新、规则变化与官方通知", icon: "bell.fill", color: .orange),
        Forum(id: 6, title: "社区治理", subtitle: "反馈建议、规则讨论与违规公示", icon: "shield.fill", color: .green)
    ]
}

struct SearchTabView: View {
    var body: some View {
        NavigationStack {
            NativeSearchView()
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
        }
    }
}

struct DirectoryView: View {
    @Environment(Reader.self) private var reader
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @State private var tab = 0
    @State private var hotPeriod: HotPeriod = .day
    @State private var forumCounts: [Int: Int] = [:]
    @State private var hotTopics: [HotPeriod: [HotTopic]] = [:]
    @State private var dailyStars: [DailyStar] = []
    @State private var announcements: [CommunityAnnouncement] = []
    @State private var expandedForumID: Int?

    private let tabs = ["分类", "热榜", "活动", "节点"]
    private let events: [(title: String, desc: String, path: String, symbol: String, color: Color)] = [
        ("抽奖", "进行中与已开奖的社区抽奖", "/index.php?sort=lucky", "ticket.fill", .orange),
        ("发卡", "积分兑换与虚拟卡密活动", "/index.php?sort=card", "creditcard.fill", .teal),
        ("红包", "随机红包与讨论红包帖", "/index.php?sort=red_packet", "envelope.fill", .pink),
        ("优选", "社区投票优选资源榜单", "/resource_vote_ranking", "star.fill", .blue)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Color.clear.frame(width: 34, height: 34)
                    Spacer()
                    Text("目录").font(.headline.weight(.bold))
                    Spacer()
                    Color.clear.frame(width: 34, height: 34)
                }
                .foregroundStyle(.primary)
                .tint(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)

                PillSegmentBar(items: tabs, selection: $tab)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)

                Divider().overlay(Color.hairline)

                switch tab {
                case 0: categoriesList
                case 1: hotList
                case 2: eventsList
                default: nodesList
                }
            }
            .background(Color.surface)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                RouteDestination(route: route)
            }
            .task(id: reader.accountRevision) {
                await refreshDirectory()
            }
        }
    }

    private var categoriesList: some View {
        List {
            ForEach(Forum.all) { forum in
                VStack(alignment: .leading, spacing: 8) {
                    NavigationLink(value: Route.forum(forum)) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: forum.icon)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(forum.color)
                                .frame(width: 24, height: 24)
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(forum.title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(forum.subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            if let count = forumCounts[forum.id] {
                                Text(Community.formatCount(count))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .padding(.top, 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    let expanded = expandedForumID == forum.id
                    Button {
                        expandedForumID = expanded ? nil : forum.id
                    } label: {
                        HStack(spacing: 4) {
                            Text("快捷筛选")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)

                    if expanded {
                        HStack(spacing: 8) {
                            NavigationLink(value: Route.feed(title: "\(forum.title) · 最新", path: "/forum/\(forum.id)?sort=post")) {
                                StatusChip(text: "最新发帖", color: forum.color)
                            }
                            NavigationLink(value: Route.feed(title: "\(forum.title) · 评论", path: "/forum/\(forum.id)?sort=comment")) {
                                StatusChip(text: "最新评论", color: .secondary)
                            }
                        }
                        .padding(.leading, 36)
                        .padding(.top, 2)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparatorTint(Color.hairline)
                .listRowBackground(Color.surface)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            _ = try? await FeedCache.shared.page(Community.home, refresh: true)
            await refreshDirectory()
        }
    }

    private var hotList: some View {
        VStack(spacing: 0) {
            Picker("时间范围", selection: $hotPeriod) {
                ForEach(HotPeriod.allCases) { p in
                    Text(p.title).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            let muted = library.mutedKeywords
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            let items = (hotTopics[hotPeriod] ?? []).filter { item in
                guard !muted.isEmpty else { return true }
                let lower = item.title.lowercased()
                return !muted.contains { lower.contains($0) }
            }
            if items.isEmpty {
                ContentUnavailableView("暂无热榜数据", systemImage: "flame", description: Text("下拉刷新即可获取最新热榜"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        let post = Post(id: item.id, title: item.title, author: "", forum: "热榜")
                        let isRead = library.isRead(item.id)
                        NavigationLink(value: Route.topic(post)) {
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(idx + 1)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(idx < 3 ? Color.biscuit : .secondary)
                                    .frame(width: 22, alignment: .center)
                                    .monospacedDigit()
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.system(size: 15.5, weight: .medium))
                                        .lineLimit(2)
                                        .foregroundStyle(isRead ? Color.secondary : Color.primary)
                                    Text(item.countText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                        .listRowSeparatorTint(Color.hairline)
                        .listRowBackground(Color.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable {
                    _ = try? await FeedCache.shared.page(Community.home, refresh: true)
                    await refreshDirectory()
                }
            }
        }
    }

    private var eventsList: some View {
        List {
            Section("社区活动") {
                ForEach(events, id: \.path) { item in
                    NavigationLink(value: Route.feed(title: item.title, path: item.path)) {
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(item.color)
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.body.weight(.semibold))
                                Text(item.desc).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .listRowSeparatorTint(Color.hairline)
                    .listRowBackground(Color.surface)
                }
            }

            Section("发现与服务") {
                NavigationLink(value: Route.leaderboard) {
                    directoryRow("用户榜单", "富豪、评论、发帖、签到、打赏、粉丝、活跃", "chart.bar.fill", .biscuit)
                }
                NavigationLink(value: Route.appsDirectory) {
                    directoryRow("应用广场", "热门与最新社区 OAuth 应用", "square.grid.2x2.fill", .blue)
                }
                NavigationLink { GachaHubView(initialTab: 1) } label: {
                    directoryRow("称号中心", "我的称号、在售交易、抽取与合成", "sparkles", .pink)
                }
                .buttonStyle(.plain)
                Button {
                    if let url = URL(string: "https://catfk.com/shop/linuxsb") { reader.openExternal(url) }
                } label: {
                    directoryRow("烧饼商店", "外部兑换商城", "bag.fill", .orange)
                }
                .buttonStyle(.plain)
            }

            if !dailyStars.isEmpty {
                Section("今日之星") {
                    ForEach(dailyStars) { star in
                        NavigationLink(value: Route.userProfile(star.userID)) {
                            HStack(spacing: 12) {
                                Avatar(url: star.avatar, name: star.name, tint: .biscuit, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(star.heading).font(.caption.weight(.semibold)).foregroundStyle(Color.biscuit)
                                    Text(star.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                }
                                Spacer()
                                Text(star.stat).font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !announcements.isEmpty {
                Section("站务公告") {
                    ForEach(announcements) { item in
                        Button {
                            if Community.isInternal(item.url) {
                                reader.openWeb(item.url)
                            } else {
                                reader.openExternal(item.url)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "megaphone.fill").foregroundStyle(.orange).frame(width: 24)
                                Text(item.title).font(.body).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            _ = try? await FeedCache.shared.page(Community.home, refresh: true)
            await refreshDirectory()
        }
    }

    private func directoryRow(_ title: String, _ desc: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(desc).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var nodesList: some View {
        NodesHubView(initialTab: .recommended, embedded: true)
    }

    private func refreshDirectory() async {
        let cached = await FeedCache.shared.peekDirectory()
        forumCounts = cached.counts
        hotTopics = cached.hot
        dailyStars = cached.stars
        announcements = cached.announcements
        if forumCounts.isEmpty || hotTopics.isEmpty {
            _ = try? await FeedCache.shared.page(Community.home)
            let updated = await FeedCache.shared.peekDirectory()
            forumCounts = updated.counts
            hotTopics = updated.hot
            dailyStars = updated.stars
            announcements = updated.announcements
        }
    }
}

struct MutedKeywordsSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""

    var body: some View {
        NavigationStack {
            List {
                Section("添加屏蔽词") {
                    HStack {
                        TextField("输入标题或作者关键词", text: $input)
                            .submitLabel(.done)
                            .onSubmit(addWord)
                        Button("添加", action: addWord)
                            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("当前屏蔽列表（\(library.mutedKeywords.count)）") {
                    if library.mutedKeywords.isEmpty {
                        Text("暂无屏蔽词").foregroundStyle(.secondary)
                    } else {
                        ForEach(library.mutedKeywords, id: \.self) { word in
                            HStack {
                                Text(word)
                                Spacer()
                                Button(role: .destructive) {
                                    library.removeMutedKeyword(word)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("关键词屏蔽")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func addWord() {
        library.addMutedKeyword(input)
        input = ""
    }
}
