import Foundation

struct NotificationBadgeResponse {
    let userID: Int
    let unread: Int

    init?(data: Data, expectedUserID: Int?) {
        func number(_ value: Any?) -> Int? {
            if let string = value as? String { return Int(string) }
            guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
            return Int(value.stringValue)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              NativeHTML.parseOKFlag(json["ok"]) == true,
              let count = number(json["unread"]), count >= 0, count <= Int32.max,
              let id = json["user_id"] == nil ? expectedUserID : number(json["user_id"]), id > 0,
              expectedUserID == nil || expectedUserID == id else { return nil }
        userID = id
        unread = count
    }
}

struct NotificationUnreadState: Codable, Equatable {
    var server: Int?
    var retained = 0
    var lastPreviewID: String?

    var badge: Int { min(Int(Int32.max), retained + (server ?? 0)) }

    func increase(to count: Int) -> Int { max(0, count - (server ?? count)) }

    @discardableResult
    mutating func observe(_ count: Int, previewID: String?) -> Int {
        let added = increase(to: count)
        guard let previewID, added > 0 else {
            server = count
            return added
        }
        // Reading the preview page marks the entire server inbox as read.
        server = 0
        guard previewID != lastPreviewID else { return 0 }
        retained = min(Int(Int32.max), retained + count)
        lastPreviewID = previewID
        return added
    }

    mutating func markViewed() { self = NotificationUnreadState(server: 0) }
}

struct NotificationBurst {
    private var userID: Int?
    private var lastDate: Date?
    private var count = 0

    mutating func add(_ added: Int, userID: Int, at date: Date) -> Int {
        let elapsed = date.timeIntervalSince(lastDate ?? .distantPast)
        if self.userID != userID || !(0..<90).contains(elapsed) { count = 0 }
        self.userID = userID
        lastDate = date
        count += added
        return count
    }
}

final class NotificationCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func claim() -> Bool {
        lock.withLock {
            guard !completed else { return false }
            completed = true
            return true
        }
    }
}

struct QuietHours {
    static let enabledKey = "notificationQuietHours"
    static let startKey = "notificationQuietStart"
    static let endKey = "notificationQuietEnd"
    static let defaultStart = 22 * 60
    static let defaultEnd = 7 * 60

    let enabled: Bool
    let start: Int
    let end: Int

    func contains(minute: Int) -> Bool {
        guard enabled else { return false }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    static func minute(of date: Date) -> Int {
        let calendar = Calendar.current
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static var active: Bool {
        let defaults = UserDefaults.standard
        return QuietHours(enabled: defaults.bool(forKey: enabledKey),
                          start: defaults.object(forKey: startKey) as? Int ?? defaultStart,
                          end: defaults.object(forKey: endKey) as? Int ?? defaultEnd).contains(minute: minute(of: .now))
    }
}
