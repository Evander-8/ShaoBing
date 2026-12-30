import Foundation
import Observation

struct ReadingScroll: Equatable {
    let id = UUID()
    let target: String
}

@MainActor @Observable final class ReadingState {
    let pages: ReadingPages
    private(set) var detail: TopicDetail?
    private(set) var index = ReadingIndex()
    private(set) var likes = ReadingLikes()
    private(set) var loading = false
    private(set) var loadError: String?
    private(set) var scroll: ReadingScroll?
    private(set) var highlighted: String?
    private var loadedToken: Int?
    private var requestID = UUID()
    var notice: String?
    var submitting = false
    var busy: Bool { loading || submitting }
    @ObservationIgnored private var visible: Set<Int> = []
    @ObservationIgnored private var lastFloor: Int?

    init(pages: ReadingPages) { self.pages = pages }

    convenience init(post: Post) {
        self.init(pages: ReadingPages { page in
            let detail = try await Community.loadTopic(post.url, page: page)
            guard detail.id == post.id else { throw URLError(.cannotParseResponse) }
            return detail
        })
    }

    func appeared(_ floor: Int, page: Int) {
        guard page == detail?.currentPage else { return }
        visible.insert(floor)
        lastFloor = floor
    }

    func disappeared(_ floor: Int, page: Int) {
        if page == detail?.currentPage { visible.remove(floor) }
    }

    func saveProgress(topic: Int, uid: Int?, incognito: Bool) {
        guard !incognito, let detail, !detail.repliesLoginRequired else { return }
        let floor = visible.contains(0) ? 0 : (index.rows.first { visible.contains($0.floor) }?.floor ?? lastFloor)
        guard let floor else { return }
        ReadingProgress().save(topic: topic, uid: uid, page: detail.currentPage, floor: floor, incognito: false)
    }

    func resetTracking() {
        visible.removeAll()
        lastFloor = nil
    }

    func filter(_ selection: ReadingFilter) {
        index.filter(selection)
        move(to: "replies")
    }

    func toggleOrder() { index.toggleOrder() }
    func toggleThread(_ floor: Int) { index.toggleThread(floor) }
    func toggleBody(_ floor: Int) { index.toggleBody(floor) }
    func showAll(expanded: Bool) { index.showAll(expanded: expanded) }

    func move(to target: String, highlight: Bool = false) {
        scroll = ReadingScroll(target: target)
        highlighted = highlight ? target : nil
        if target == "floor-0" { lastFloor = 0 }
    }

    func finishScroll(_ request: ReadingScroll) {
        if request == scroll { highlighted = nil; scroll = nil }
    }

    private func display(_ page: TopicDetail) {
        let same = detail?.currentPage == page.currentPage
        if !same { resetTracking() }
        detail = page
        index = ReadingIndex(page.replies, preserving: index, samePage: same)
        likes.refresh()
    }

    func syncLike(_ result: ReplyLikeResult, action: ReplyLikeAction, count: Int) {
        likes.apply(result, action: action, count: count)
        pages.invalidate()
    }

    private func load(replace: Bool = false, _ operation: () async throws -> Void) async {
        guard !loading || replace else { return }
        let id = UUID()
        requestID = id
        loading = true
        loadError = nil
        defer { if requestID == id { loading = false } }
        do {
            try await operation()
        } catch {
            guard id == requestID, !Task.isCancelled, !(error is CancellationError) else { return }
            if detail == nil { loadError = Community.friendlyError(error) }
            else { notice = Community.friendlyError(error) }
        }
    }

    func open(token: Int, floor: Int?, hint: Int?) async {
        guard detail == nil || loadedToken != token else { return }
        if detail != nil {
            await refresh(token: token)
            return
        }
        await load(replace: true) {
            let first = try await pages.page(1)
            loadedToken = token
            display(first)
            if let floor, floor > 0, !first.repliesLoginRequired {
                try await locate(floor, from: first, hint: hint)
            }
        }
    }

    func refresh(token: Int, reveal: Int? = nil) async {
        await load(replace: true) {
            pages.invalidate()
            let page = try await pages.page(detail?.currentPage ?? 1)
            loadedToken = token
            display(page)
            if let reveal {
                index.reveal(reveal)
                if let row = index.rows.first(where: { $0.floor == reveal }), row.childCount > 0, !row.isExpanded {
                    index.toggleThread(reveal)
                }
            }
        }
    }

    func changePage(_ number: Int) async {
        guard !busy, let detail, number != detail.currentPage, (1...detail.totalPages).contains(number) else { return }
        await load {
            display(try await pages.page(number))
            move(to: "replies")
        }
    }

    func jump(_ floor: Int, hint: Int? = nil, block: Int? = nil) async {
        guard !busy, let detail else { return }
        if floor == 0 {
            move(to: block.map { "block-\($0)" } ?? "floor-0", highlight: true)
            return
        }
        await load { try await locate(floor, from: detail, hint: hint) }
    }

    private func locate(_ floor: Int, from page: TopicDetail, hint: Int?) async throws {
        guard let target = try await pages.locate(floor, from: page, hint: hint) else {
            notice = page.repliesLoginRequired ? "请登录后查看回复" : "未找到 #\(floor) 楼，可能已被删除或不可见"
            return
        }
        if target.currentPage != page.currentPage { display(target) }
        highlight(floor)
    }

    func latest() async {
        guard !busy, let detail else { return }
        await load {
            guard let target = try await pages.latest(from: detail) else {
                notice = detail.repliesLoginRequired ? "请登录后查看回复" : "暂无回复"
                return
            }
            if target.page.currentPage != detail.currentPage { display(target.page) }
            highlight(target.floor)
        }
    }

    private func highlight(_ floor: Int) {
        index.reveal(floor)
        lastFloor = floor
        move(to: "floor-\(floor)", highlight: true)
    }
}
