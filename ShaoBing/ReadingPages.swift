import Foundation

@MainActor final class ReadingPages {
    private let fetch: (Int) async throws -> TopicDetail
    private var cache: [Int: TopicDetail] = [:]
    private var order: [Int] = []
    private var pending: [Int: Task<TopicDetail, Error>] = [:]
    private var revision = 0

    init(fetch: @escaping (Int) async throws -> TopicDetail) {
        self.fetch = fetch
    }

    func invalidate() {
        revision += 1
        for task in pending.values { task.cancel() }
        pending.removeAll()
        cache.removeAll()
        order.removeAll()
    }

    func page(_ number: Int) async throws -> TopicDetail {
        try Task.checkCancellation()
        if let detail = cache[number] { return detail }
        let token = revision
        if let request = pending[number] {
            let detail = try await request.value
            try Task.checkCancellation()
            guard token == revision else { throw CancellationError() }
            return detail
        }
        let request = Task { [fetch] in try await fetch(number) }
        pending[number] = request
        defer { if token == revision { pending[number] = nil } }
        let detail = try await request.value
        guard token == revision else { throw CancellationError() }
        cache[number] = detail
        order.append(number)
        if order.count > 4 { cache.removeValue(forKey: order.removeFirst()) }
        try Task.checkCancellation()
        return detail
    }

    func locate(_ floor: Int, from current: TopicDetail, hint: Int? = nil) async throws -> TopicDetail? {
        guard floor > 0, !current.repliesLoginRequired else { return nil }
        func contains(_ detail: TopicDetail) -> Bool { detail.replies.contains { $0.floor == floor } }
        if contains(current) { return current }
        if let found = cache.values.first(where: contains) { return found }
        let count = max(1, current.totalPages)
        guard count > 1 else { return nil }
        if let hint, hint != current.currentPage, (1...count).contains(hint) {
            let candidate = try await page(hint)
            if contains(candidate) { return candidate }
        }
        let first = current.currentPage == 1 ? current : try await page(1)
        if contains(first) { return first }
        let last = current.currentPage == count ? current : try await page(count)
        if contains(last) { return last }
        let descending = (first.replies.map(\.floor).max() ?? 0) > (last.replies.map(\.floor).max() ?? Int.max)
        var ranges = [(2, count - 1)]
        while let (low, high) = ranges.popLast() {
            guard low <= high else { continue }
            let mid = low + (high - low) / 2
            let candidate = mid == current.currentPage ? current : try await page(mid)
            if contains(candidate) { return candidate }
            guard let minimum = candidate.replies.map(\.floor).min(), let maximum = candidate.replies.map(\.floor).max() else {
                ranges.append((low, mid - 1))
                ranges.append((mid + 1, high))
                continue
            }
            if (minimum...maximum).contains(floor) { continue }
            if (floor < minimum) != descending { ranges.append((low, mid - 1)) }
            else { ranges.append((mid + 1, high)) }
        }
        return nil
    }

    func latest(from current: TopicDetail) async throws -> (page: TopicDetail, floor: Int)? {
        guard !current.repliesLoginRequired else { return nil }
        let first = current.currentPage == 1 ? current : try await page(1)
        var best = first
        var last = max(current.totalPages, first.totalPages)
        while last > 1 {
            let candidate = last == current.currentPage ? current : try await page(last)
            if !candidate.replies.isEmpty {
                if (candidate.replies.map(\.floor).max() ?? 0) > (best.replies.map(\.floor).max() ?? 0) { best = candidate }
                break
            }
            last -= 1
        }
        guard let floor = best.replies.map(\.floor).max() else { return nil }
        return (best, floor)
    }
}

struct ReadingProgress {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ uid: Int?) -> String { "readProgress.\(uid.map(String.init) ?? "guest")" }

    func clear(uid: Int?) { defaults.removeObject(forKey: key(uid)) }

    func saved(topic: Int, uid: Int?, incognito: Bool) -> (page: Int, floor: Int)? {
        guard !incognito, let entries = defaults.array(forKey: key(uid)) as? [[Int]],
              let entry = entries.first(where: { $0.count == 3 && $0[0] == topic }), entry[1] > 0, entry[2] > 0 else { return nil }
        return (entry[1], entry[2])
    }

    func save(topic: Int, uid: Int?, page: Int, floor: Int, incognito: Bool) {
        guard !incognito, page > 0, floor >= 0 else { return }
        let name = key(uid)
        var entries = defaults.array(forKey: name) as? [[Int]] ?? []
        if entries.first == [topic, page, floor] { return }
        entries.removeAll { $0.first == topic }
        if floor > 0 { entries.insert([topic, page, floor], at: 0) }
        defaults.set(Array(entries.prefix(120)), forKey: name)
    }
}

struct ReadingLikes {
    private(set) var values: [Int: (count: Int, liked: Bool)] = [:]

    mutating func refresh() { values.removeAll() }

    mutating func apply(_ result: ReplyLikeResult, action: ReplyLikeAction, count: Int) {
        guard result.ok else { return }
        let previous = values[action.replyID] ?? (count: count, liked: action.liked)
        let liked = result.liked ?? !previous.liked
        let delta = liked == previous.liked ? 0 : (liked ? 1 : -1)
        values[action.replyID] = (max(0, result.count ?? previous.count + delta), liked)
    }
}

enum ReadingFavorite {
    @MainActor static func submit(_ perform: () async throws -> (Bool, String)) async -> String {
        do {
            let (ok, message) = try await perform()
            if ok { return message.isEmpty ? "站内收藏状态已更新" : message }
            return message.isEmpty ? "未能确认收藏结果，请刷新核对" : "收藏操作失败：\(message)"
        } catch {
            return "收藏操作失败：\(Community.friendlyError(error))"
        }
    }
}
