import XCTest
@testable import ShaoBing

final class ReadingTests: XCTestCase {
    private func reply(_ floor: Int, parent: Int? = nil, author: String = "甲", op: Bool = false,
                       text: String = "内容") -> TopicReply {
        TopicReply(id: floor + 700, floor: floor, parentFloor: parent, replyRef: "", author: author,
                   avatar: nil, isOP: op, time: "", blocks: [.paragraph(AttributedString(text))], likes: 0)
    }

    private func page(_ number: Int, _ replies: [TopicReply], count: Int = 3) -> TopicDetail {
        TopicDetail(id: 1, title: "标题", forum: "", forumID: nil, author: "楼主", authorUID: "",
                    authorTitle: "", avatar: nil, time: "", editedNote: "", views: "", repliesCount: replies.count,
                    likes: 0, tags: [], blocks: [.quote("引文"), .code("Swift code")], replies: replies,
                    repliesLoginRequired: false, recommendedNodes: [], currentPage: number, totalPages: count, nextPage: nil)
    }

    func testJumpRevealsNestedReplyEvenWhenParentAppearsLater() {
        var index = ReadingIndex([reply(9, parent: 6), reply(6, parent: 3), reply(3), reply(10, parent: 1)])
        XCTAssertEqual(index.rows.map(\.floor), [3, 10])
        index.reveal(9)
        XCTAssertEqual(index.rows.map(\.floor), [3, 6, 9, 10])
        XCTAssertEqual(index.rows.first?.childCount, 2)
        index.toggleThread(3)
        XCTAssertEqual(index.rows.map(\.floor), [3, 10])
        index.showAll(expanded: true)
        index.toggleOrder()
        XCTAssertEqual(index.rows.map(\.floor), [10, 3, 6, 9])
        index.showAll(expanded: false)
        XCTAssertEqual(index.rows.map(\.floor), [10, 3])
    }

    func testCollapseIsPerFloorAndRevealOpensBothParentAndChild() {
        var index = ReadingIndex([reply(1), reply(2, parent: 1), reply(3)])
        index.showAll(expanded: true)
        index.toggleBody(2)
        XCTAssertEqual(index.collapsed, [2])
        index.showAll(expanded: false)
        index.reveal(2)
        XCTAssertEqual(index.collapsed, [3])
        XCTAssertEqual(index.rows.map(\.floor), [1, 2, 3])
        index.showAll(expanded: true)
        XCTAssertTrue(index.collapsed.isEmpty)
    }

    func testCyclesAndDuplicatesDoNotLoseUniqueFloors() {
        var index = ReadingIndex([reply(1, parent: 2), reply(2, parent: 1), reply(3, parent: 2), reply(3)])
        index.showAll(expanded: true)
        XCTAssertEqual(index.rows.map(\.floor).sorted(), [1, 2, 3])
    }

    func testAuthorFilterIncludesHiddenChildrenAndReleasesForOtherFloor() {
        var index = ReadingIndex([reply(1), reply(2, parent: 1, author: "乙", op: true), reply(3, author: "乙")])
        index.filter(.op)
        XCTAssertEqual(index.rows.map(\.floor), [2])
        index.filter(.author("乙"))
        XCTAssertEqual(index.rows.map(\.floor), [2, 3])
        index.reveal(1)
        XCTAssertEqual(index.selection, .all)
        XCTAssertTrue(index.rows.contains { $0.floor == 1 })
    }

    func testReferenceAndShareUseFloorForNavigationAndReplyIDForWebAnchor() {
        XCTAssertEqual(ReadingReference.floor(parent: nil, label: "引用 @用户77 #32"), 32)
        XCTAssertEqual(ReadingReference.floor(parent: 2, label: "#32"), 2)
        XCTAssertNil(ReadingReference.floor(parent: nil, label: "回复用户77"))
        let url = ReadingReference.link(topic: 42, page: 2, reply: reply(53))
        XCTAssertEqual(url.path, "/topic/42")
        XCTAssertEqual(url.query, "p=2&floor=53")
        XCTAssertEqual(url.fragment, "replyid753")
    }

    @MainActor func testOpeningSameTopicReusesPageAndRefreshRestoresServerLikes() async {
        var requests: [Int] = []
        let state = ReadingState(pages: ReadingPages { number in
            requests.append(number)
            return self.page(number, [self.reply(1), self.reply(2, parent: 1)])
        })
        await state.open(token: 1, floor: 2, hint: nil)
        XCTAssertEqual(state.highlighted, "floor-2")
        XCTAssertEqual(state.index.rows.map(\.floor), [1, 2])
        await state.open(token: 1, floor: nil, hint: nil)
        XCTAssertEqual(requests, [1])
        state.syncLike(ReplyLikeResult(ok: true, message: "", count: 4, liked: true),
                       action: ReplyLikeAction(replyID: 701, csrf: "", liked: false, tiers: []), count: 3)
        XCTAssertEqual(state.likes.values[701]?.count, 4)
        await state.refresh(token: 2)
        XCTAssertNil(state.likes.values[701])
        XCTAssertEqual(requests, [1, 1])
    }

    func testSearchFindsTitleBodyAndCollapsedChildrenWithoutRepeatingBodyAcrossPages() {
        let detail = page(1, [reply(1), reply(2, parent: 1, text: "一段 SWIFT 示例")])
        XCTAssertEqual(ReadingMatch.find("  swift ", in: detail).map(\.floor), [0, 2])
        XCTAssertEqual(ReadingMatch.find("引文", in: detail).first?.block, 0)
        XCTAssertEqual(ReadingMatch.find("标题", in: detail).first?.floor, 0)
        XCTAssertTrue(ReadingMatch.find("  ", in: detail).isEmpty)
        XCTAssertTrue(ReadingMatch.find("swift", in: page(2, []), includeBody: false).isEmpty)
    }

    @MainActor func testFloorLookupUsesRealPageRangesCachesHitsAndRespectsReverseOrder() async throws {
        let pages = [1: page(1, [reply(7), reply(6)]), 2: page(2, [reply(4), reply(3)]), 3: page(3, [reply(2), reply(1)])]
        var requests: [Int] = []
        let store = ReadingPages { number in
            requests.append(number)
            return try XCTUnwrap(pages[number])
        }
        let first = try await store.page(1)
        let match = try await store.locate(3, from: first)
        XCTAssertEqual(match?.currentPage, 2)
        let missing = try await store.locate(5, from: first)
        XCTAssertNil(missing)
        let latest = try await store.latest(from: first)
        XCTAssertEqual(latest?.floor, 7)
        XCTAssertEqual(Set(requests).count, requests.count)
        store.invalidate()
        _ = try await store.page(1)
        XCTAssertEqual(requests.filter { $0 == 1 }.count, 2)
    }

    @MainActor func testLookupSkipsEmptyPagesAndHonorsSavedPageHint() async throws {
        let first = page(1, [reply(1)])
        var requests: [Int] = []
        let store = ReadingPages { number in
            requests.append(number)
            return self.page(number, number == 3 ? [self.reply(88)] : [])
        }
        let found = try await store.locate(88, from: first, hint: 3)
        XCTAssertEqual(found?.currentPage, 3)
        XCTAssertEqual(requests, [3])
        let latest = try await store.latest(from: first)
        XCTAssertEqual(latest?.floor, 88)
        let missing = try await store.locate(40, from: first)
        XCTAssertNil(missing)
    }

    func testProgressIsPrivateAndScopedByUserAndTopic() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadingProgress(defaults: defaults)
        store.save(topic: 11, uid: 22, page: 3, floor: 119, incognito: false)
        XCTAssertNil(store.saved(topic: 11, uid: 23, incognito: false))
        XCTAssertNil(store.saved(topic: 12, uid: 22, incognito: false))
        XCTAssertNil(store.saved(topic: 11, uid: 22, incognito: true))
        store.save(topic: 11, uid: 22, page: 1, floor: 5, incognito: true)
        let saved = store.saved(topic: 11, uid: 22, incognito: false)
        XCTAssertEqual(saved?.page, 3)
        XCTAssertEqual(saved?.floor, 119)
        store.save(topic: 11, uid: nil, page: 1, floor: 7, incognito: false)
        store.clear(uid: 22)
        XCTAssertNil(store.saved(topic: 11, uid: 22, incognito: false))
        XCTAssertEqual(store.saved(topic: 11, uid: nil, incognito: false)?.floor, 7)
    }

    func testLikeOverrideIsClearedOnRefreshAndRepeatedStateDoesNotIncrement() {
        var likes = ReadingLikes()
        let action = ReplyLikeAction(replyID: 701, csrf: "", liked: false, tiers: [])
        let success = ReplyLikeResult(ok: true, message: "", count: nil, liked: true)
        likes.apply(success, action: action, count: 5)
        likes.apply(success, action: action, count: 5)
        XCTAssertEqual(likes.values[701]?.count, 6)
        likes.refresh()
        XCTAssertNil(likes.values[701])
    }

    @MainActor func testFavoriteErrorDoesNotReportSuccess() async {
        let failure = await ReadingFavorite.submit { throw URLError(.timedOut) }
        XCTAssertTrue(failure.contains("失败"))
        let rejected = await ReadingFavorite.submit { (false, "请重新登录") }
        XCTAssertTrue(rejected.contains("请重新登录"))
    }
}
