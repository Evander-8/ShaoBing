import SwiftUI
import UserNotifications
import BackgroundTasks
import UIKit

enum NotificationPreviewMode: String, CaseIterable, Identifiable {
    case countOnly
    case showContent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .countOnly: "仅提示条数（保留原站未读）"
        case .showContent: "显示通知内容（会自动标为已读）"
        }
    }

    var shortLabel: String {
        switch self {
        case .countOnly: "仅提示条数"
        case .showContent: "显示通知内容"
        }
    }
}

enum NotificationPollInterval: Int, CaseIterable, Identifiable {
    case s15 = 15
    case s20 = 20
    case s30 = 30
    case s60 = 60

    var id: Int { rawValue }

    var label: String { "\(rawValue) 秒" }
}

final class AppNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: NotificationMonitor.refreshTaskID,
            using: .main
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Self.handleBackgroundRefresh(refreshTask)
        }
        return true
    }

    static func scheduleBackgroundRefresh() {
        guard !PowerPolicy.isConserving else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: NotificationMonitor.refreshTaskID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: NotificationMonitor.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handleBackgroundRefresh(_ task: BGAppRefreshTask) {
        guard !PowerPolicy.isConserving else {
            task.setTaskCompleted(success: true)
            return
        }
        scheduleBackgroundRefresh()
        let completion = NotificationCompletion()
        let work = Task { @MainActor in
            let ok = await NotificationMonitor.shared.check(expectedUserID: nil, isBackground: true)
            if completion.claim() { task.setTaskCompleted(success: ok) }
        }
        task.expirationHandler = { [weak task] in
            guard completion.claim() else { return }
            work.cancel()
            task?.setTaskCompleted(success: false)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard NotificationMonitor.shared.mayPresent(notification.request.content.userInfo) else { return [] }
        return [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        NotificationMonitor.shared.requestOpen(response.notification.request.content.userInfo)
    }
}

@Observable @MainActor final class NotificationMonitor {
    static let shared = NotificationMonitor()
    static let refreshTaskID = "com.local.shaobing.reader.refresh"
    private static let enabledKey = "localNotificationAlerts"
    private static let previewModeKey = "localNotificationPreviewMode"
    private static let pollIntervalKey = "localNotificationPollInterval"
    private static let accountKey = "notificationLastAccount"

    private(set) var unreadCount = 0
    private(set) var permissionDenied = false
    private(set) var inboxRevision = 0
    var openNotificationsRequested = false
    private var pendingInfo: [AnyHashable: Any] = [:]

    var localAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(localAlertsEnabled, forKey: Self.enabledKey)
            if localAlertsEnabled {
                Task { await refreshAuthorizationStatus(requestIfNeeded: true) }
            } else if let userID = lastObservedUserID {
                clearAlerts(userID)
            }
        }
    }

    var previewMode: NotificationPreviewMode {
        didSet { UserDefaults.standard.set(previewMode.rawValue, forKey: Self.previewModeKey) }
    }

    var pollInterval: NotificationPollInterval {
        didSet { UserDefaults.standard.set(pollInterval.rawValue, forKey: Self.pollIntervalKey) }
    }

    private var lastObservedUserID: Int?
    private var state = NotificationUnreadState()
    private var burst = NotificationBurst()
    private var checkID: UUID?
    private var lastAppliedBadge: Int?
    private var applyingBadge = false

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        localAlertsEnabled = defaults.bool(forKey: Self.enabledKey)
        let rawMode = defaults.string(forKey: Self.previewModeKey) ?? ""
        previewMode = NotificationPreviewMode(rawValue: rawMode) ?? .countOnly
        let rawInterval = defaults.integer(forKey: Self.pollIntervalKey)
        pollInterval = NotificationPollInterval(rawValue: rawInterval) ?? .s20
    }

    private func selectAccount(_ userID: Int) {
        guard userID != lastObservedUserID else { return }
        let defaults = UserDefaults.standard
        let previous = defaults.integer(forKey: Self.accountKey)
        if previous > 0, previous != userID { clearAlerts(previous) }
        defaults.set(userID, forKey: Self.accountKey)
        lastObservedUserID = userID
        checkID = nil
        lastAppliedBadge = nil
        if let data = defaults.data(forKey: "notificationState.\(userID)"),
           let saved = try? JSONDecoder().decode(NotificationUnreadState.self, from: data) {
            state = saved
        } else {
            let key = String(userID)
            let server = defaults.dictionary(forKey: "lastServerUnreadByUser")?[key] as? Int
            let retained = defaults.dictionary(forKey: "retainedLocalUnreadByUser")?[key] as? Int ?? 0
            state = NotificationUnreadState(server: server, retained: retained)
        }
        unreadCount = state.badge
    }

    private func saveState(_ userID: Int) {
        unreadCount = state.badge
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: "notificationState.\(userID)")
        }
    }

    private func applyBadgeCount() async {
        guard !applyingBadge else { return }
        applyingBadge = true
        defer { applyingBadge = false }
        while lastAppliedBadge != unreadCount {
            let count = unreadCount
            do {
                try await UNUserNotificationCenter.current().setBadgeCount(count)
                lastAppliedBadge = count
            } catch {
                lastAppliedBadge = nil
                if count == unreadCount { return }
            }
        }
    }

    private func identifier(_ userID: Int) -> String { "shaobing-unread-\(userID)" }

    private func clearAlerts(_ userID: Int) {
        burst = NotificationBurst()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier(userID)])
        center.removeDeliveredNotifications(withIdentifiers: [identifier(userID)])
    }

    func reset() {
        if let userID = lastObservedUserID {
            clearAlerts(userID)
            UserDefaults.standard.removeObject(forKey: Self.accountKey)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
        }
        checkID = nil
        unreadCount = 0
        state = NotificationUnreadState()
        lastObservedUserID = nil
        lastAppliedBadge = nil
        Task { await applyBadgeCount() }
    }

    func mayPresent(_ info: [AnyHashable: Any]) -> Bool {
        guard let id = info["userID"] as? Int else { return false }
        return id == lastObservedUserID && unreadCount > 0 && localAlertsEnabled && !QuietHours.active
    }

    func requestOpen(_ info: [AnyHashable: Any]) {
        pendingInfo = info
        openNotificationsRequested = true
    }

    func consumeTarget(userID: Int) -> NotificationTarget? {
        defer {
            pendingInfo = [:]
            openNotificationsRequested = false
        }
        return NotificationTarget(userInfo: pendingInfo, userID: userID)
    }

    func refreshAuthorizationStatus(requestIfNeeded: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if requestIfNeeded && settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            settings = await center.notificationSettings()
        }
        permissionDenied = settings.authorizationStatus == .denied
    }

    func markViewedInApp(expectedUserID: Int) async {
        guard expectedUserID > 0, lastObservedUserID == nil || lastObservedUserID == expectedUserID else { return }
        selectAccount(expectedUserID)
        checkID = nil
        clearAlerts(expectedUserID)
        let needsCalibration = (state.server ?? 0) > 0
        state.markViewed()
        saveState(expectedUserID)
        lastAppliedBadge = nil
        await applyBadgeCount()
        if needsCalibration, lastObservedUserID == expectedUserID {
            _ = await poll(expectedUserID: expectedUserID, allowPrompt: false, isBackground: false, calibrating: true)
        }
    }

    @discardableResult
    func check(expectedUserID: Int?, allowPrompt: Bool = false, isBackground: Bool = false) async -> Bool {
        if !isBackground, expectedUserID == nil {
            reset()
            return false
        }
        if isBackground && PowerPolicy.isConserving { return false }
        return await poll(expectedUserID: expectedUserID, allowPrompt: allowPrompt, isBackground: isBackground, calibrating: false)
    }

    private func poll(expectedUserID: Int?, allowPrompt: Bool, isBackground: Bool, calibrating: Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        if let expectedUserID, !isBackground {
            guard expectedUserID > 0 else { return false }
            selectAccount(expectedUserID)
        }
        guard checkID == nil else { return false }
        let token = UUID()
        checkID = token
        defer { if checkID == token { checkID = nil } }
        func current() -> Bool { checkID == token && !Task.isCancelled }

        if !isBackground {
            if allowPrompt && localAlertsEnabled {
                await refreshAuthorizationStatus(requestIfNeeded: true)
                lastAppliedBadge = nil
            }
            await applyBadgeCount()
        }
        guard current(),
              let (data, _) = try? await Community.loadHTML(Community.url("/notification_live_badge_status")), current(),
              let response = NotificationBadgeResponse(data: data, expectedUserID: expectedUserID) else { return false }
        let userID = response.userID
        if isBackground {
            let savedID = UserDefaults.standard.integer(forKey: Self.accountKey)
            guard !PowerPolicy.isConserving, savedID == 0 || savedID == userID,
                  lastObservedUserID == nil || lastObservedUserID == userID else { return false }
            selectAccount(userID)
            checkID = token
        }
        guard lastObservedUserID == userID else { return false }
        let count = response.unread
        let shouldAlert = !calibrating && localAlertsEnabled && !QuietHours.active && state.increase(to: count) > 0
        var preview: AccountRecord?
        var authorized = false
        if shouldAlert {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard current() else { return false }
            permissionDenied = settings.authorizationStatus == .denied
            authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if authorized && previewMode == .showContent && localAlertsEnabled && !QuietHours.active {
                let url = Community.url(AccountListKind.notifications.path(userID))
                if let page = try? await Community.load(url, accountList: .notifications, userID: userID) {
                    guard page.account.userID == userID else { return false }
                    preview = page.records.first
                }
            }
        }
        guard current() else { return false }
        let previous = state
        let added = state.observe(count, previewID: preview?.notificationID)
        if previous != state {
            saveState(userID)
            if state.badge == 0 { clearAlerts(userID) }
            if !calibrating && (added > 0 || (previous.server == nil && count > 0)) { inboxRevision += 1 }
        }
        await applyBadgeCount()
        guard current() else { return false }
        if shouldAlert && authorized && added > 0 && localAlertsEnabled && !QuietHours.active {
            await postLocalNotification(userID: userID, added: added, preview: previewMode == .showContent ? preview : nil)
        }
        return current()
    }

    private func postLocalNotification(userID: Int, added: Int, preview: AccountRecord?) async {
        let total = min(unreadCount, burst.add(added, userID: userID, at: .now))
        let content = UNMutableNotificationContent()
        content.title = "烧饼社区"
        content.body = "你有 \(total) 条新的未读通知（共 \(unreadCount) 条）"
        content.sound = .default
        content.threadIdentifier = identifier(userID)
        content.userInfo = ["userID": userID]
        if let preview {
            let header = [preview.title, preview.badge].filter { !$0.isEmpty }.joined(separator: " · ")
            if !header.isEmpty { content.title = header }
            let summary = preview.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty {
                content.body = String(summary.prefix(200)) + (total > 1 ? "（另有 \(total - 1) 条新通知）" : "")
            }
            if let target = NotificationTarget(record: preview, userID: userID) {
                content.userInfo = target.userInfo(userID: userID)
            }
        }
        let request = UNNotificationRequest(identifier: identifier(userID), content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        try? await center.add(request)
        if lastObservedUserID != userID || unreadCount == 0 || !localAlertsEnabled {
            center.removeDeliveredNotifications(withIdentifiers: [request.identifier])
        }
    }
}
