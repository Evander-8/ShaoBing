import XCTest
@testable import ShaoBing

final class NotificationTests: XCTestCase {
    func testFailedPreviewKeepsServerBaseline() {
        var state = NotificationUnreadState(server: 0)
        XCTAssertEqual(state.observe(1, previewID: nil), 1)
        XCTAssertEqual(state.server, 1)
        XCTAssertEqual(state.retained, 0)
        XCTAssertEqual(state.observe(1, previewID: nil), 0)
        XCTAssertEqual(state.badge, 1)
        XCTAssertEqual(state.observe(2, previewID: "second"), 1)
        XCTAssertEqual(state.badge, 2)
        XCTAssertEqual(state.observe(0, previewID: nil), 0)
        XCTAssertEqual(state.badge, 2)
    }

    func testRepeatedPreviewDoesNotIncrementRetainedCount() {
        var state = NotificationUnreadState(server: 0)
        XCTAssertEqual(state.observe(1, previewID: "first"), 1)
        XCTAssertEqual(state.observe(1, previewID: "first"), 0)
        XCTAssertEqual(state.badge, 1)
        XCTAssertEqual(state.observe(1, previewID: "other"), 1)
        XCTAssertEqual(state.observe(1, previewID: nil), 1)
        XCTAssertEqual(state.badge, 3)
        state.markViewed()
        XCTAssertEqual(state.badge, 0)
        XCTAssertEqual(state.observe(1, previewID: "first"), 1)
    }

    func testFirstObservationAndServerCorrectionAreSilent() {
        var state = NotificationUnreadState()
        XCTAssertEqual(state.observe(4, previewID: nil), 0)
        XCTAssertEqual(state.badge, 4)
        XCTAssertEqual(state.observe(2, previewID: nil), 0)
        XCTAssertEqual(state.badge, 2)
        XCTAssertEqual(state.observe(0, previewID: nil), 0)
        XCTAssertEqual(state.badge, 0)
    }

    func testBadgeResponseMustBeValidAndBelongToExpectedUser() {
        func parse(_ raw: String) -> Int? {
            NotificationBadgeResponse(data: Data(raw.utf8), expectedUserID: 7)?.unread
        }
        XCTAssertEqual(parse(#"{"ok":true,"user_id":"7","unread":"2"}"#), 2)
        XCTAssertNil(parse(#"{"ok":true,"user_id":8,"unread":2}"#))
        XCTAssertNil(parse(#"{"ok":true,"user_id":7}"#))
        XCTAssertNil(parse(#"{"ok":true,"user_id":7,"unread":false}"#))
        XCTAssertNil(parse(#"{"ok":true,"user_id":7,"unread":-1}"#))
        XCTAssertNil(parse(#"{"ok":false,"user_id":7,"unread":0}"#))
        XCTAssertNil(NotificationBadgeResponse(data: Data(#"{"ok":true,"unread":2}"#.utf8), expectedUserID: nil))
    }

    func testBurstMergesOnlyWithinWindowAndAccount() {
        var burst = NotificationBurst()
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(burst.add(1, userID: 7, at: now), 1)
        XCTAssertEqual(burst.add(2, userID: 7, at: now.addingTimeInterval(30)), 3)
        XCTAssertEqual(burst.add(1, userID: 8, at: now.addingTimeInterval(31)), 1)
        XCTAssertEqual(burst.add(2, userID: 8, at: now.addingTimeInterval(300)), 2)
    }

    func testQuietHoursIncludeStartAndExcludeEnd() {
        let night = QuietHours(enabled: true, start: 1320, end: 420)
        XCTAssertTrue(night.contains(minute: 1320))
        XCTAssertTrue(night.contains(minute: 0))
        XCTAssertFalse(night.contains(minute: 420))
        XCTAssertFalse(night.contains(minute: 1319))
        XCTAssertTrue(QuietHours(enabled: true, start: 600, end: 720).contains(minute: 705))
        XCTAssertFalse(QuietHours(enabled: false, start: 600, end: 720).contains(minute: 705))
        XCTAssertTrue(QuietHours(enabled: true, start: 600, end: 600).contains(minute: 0))
    }

    func testExpirationAndCompletionShareOneClaim() {
        let completion = NotificationCompletion()
        XCTAssertTrue(completion.claim())
        XCTAssertFalse(completion.claim())
    }

    private func record(_ badge: String, _ path: String? = nil, body: String = "") -> AccountRecord {
        AccountRecord(title: "饼友", subtitle: body, value: "今天", url: path.map(Community.url), avatar: nil, badge: badge)
    }

    func testCategoryCacheDeduplicatesOverlappingPagesAndRetainsEmptyCategoryCursor() {
        let like = record("点赞", "/topic/3#floor-8")
        let reply = record("回复", "/topic/3?floor=9")
        let next = Community.url("/user/7?tab=notifications&p=2")
        var cache = NotificationInboxCache()
        cache.append([like, like], next: next, userID: 7)
        XCTAssertEqual(cache.entries(for: .likes).count, 1)
        XCTAssertTrue(cache.entries(for: .interaction).isEmpty)
        XCTAssertEqual(cache.next, next)
        cache.append([like, reply], next: nil, userID: 7)
        XCTAssertEqual(cache.entries(for: .all).count, 2)
        XCTAssertEqual(cache.entries(for: .interaction).first?.record, reply)
        cache.append([reply], next: next, userID: 8)
        XCTAssertEqual(cache.entries(for: .all).count, 1)
        XCTAssertNil(cache.next)
    }

    func testNativeTargetsAndAccountBoundPayload() throws {
        let samples: [(AccountRecord, NotificationTarget)] = [
            (record("私信", "/direct_messages/3"), .direct(3)),
            (record("回复", "/topic/3?p=2#floor-58"), .topic(id: 3, floor: 58)),
            (record("提及", "/topic/3?floor=8"), .topic(id: 3, floor: 8)),
            (record("点赞", "/topic/3", body: "点赞了你的第 9 楼回复"), .topic(id: 3, floor: 9)),
            (record("回复", "/topic/3?p=2#replyid-1234"), .reply(topic: 3, id: 1234, page: 2)),
            (record("积分", "/user/7?tab=points_rewards"), .points),
            (record("打赏", "/topic/99"), .topic(id: 99, floor: nil)),
            (record("称号", "/gacha_market"), .titles(1)),
            (record("称号", nil, body: "获得新称号，消耗积分"), .titles(0))
        ]
        for (row, expected) in samples {
            let target = try XCTUnwrap(NotificationTarget(record: row, userID: 7))
            XCTAssertEqual(target, expected)
            let info = target.userInfo(userID: 7)
            XCTAssertEqual(NotificationTarget(userInfo: info, userID: 7), expected)
            XCTAssertNil(NotificationTarget(userInfo: info, userID: 8))
        }
    }

    func testReplyAnchorMustMatchARealFloor() {
        let html = Data(#"<ul class="topic-post-list"><li id="replyid123" data-floor="42"></li><li id="replyid456"><a class="post-floor">#43</a></li><li id="post-789" data-floor="44"></li><li id="comment-790" data-reply-id="790" data-floor="45"></li></ul>"#.utf8)
        XCTAssertEqual(NotificationTarget.replyFloor(in: html, replyID: 123), 42)
        XCTAssertEqual(NotificationTarget.replyFloor(in: html, replyID: 456), 43)
        XCTAssertEqual(NotificationTarget.replyFloor(in: html, replyID: 789), 44)
        XCTAssertEqual(NotificationTarget.replyFloor(in: html, replyID: 790), 45)
        XCTAssertNil(NotificationTarget.replyFloor(in: html, replyID: 42))
        let shared = record("回复", "/topic/3?p=2&floor=58#replyid1234")
        XCTAssertEqual(NotificationTarget(record: shared, userID: 7), .topic(id: 3, floor: 58))
        let postAnchor = record("提及", "/topic/3?p=2#post-1234")
        XCTAssertEqual(NotificationTarget(record: postAnchor, userID: 7), .reply(topic: 3, id: 1234, page: 2))
    }

    func testMalformedTargetDoesNotOpenAnUnrelatedTopicOrChat() {
        XCTAssertNil(NotificationTarget(record: record("回复", "/topic/9?floor=unknown"), userID: 7))
        XCTAssertNil(NotificationTarget(record: record("点赞", "/topic/9?floor=2&floor=8"), userID: 7))
        XCTAssertNil(NotificationTarget(record: record("回复", "/topic/9#replyidXYZ"), userID: 7))
        XCTAssertNil(NotificationTarget(userInfo: NotificationTarget.direct(7).userInfo(userID: 7), userID: 7))
    }

    func testInvalidOrMissingTargetStaysInList() {
        for item in [record("私信", "/direct_messages"), record("私信", "/direct_messages/0"),
                     record("回复", "/user/3"), record("提及"), record("点赞", "/topic/0"),
                     record("积分", "/user/9?tab=points_rewards"), record("系统", "/logout"),
                     record("回复", "https://example.org/topic/4#floor-1")] {
            XCTAssertNil(NotificationTarget(record: item, userID: 7))
        }
        XCTAssertNil(NotificationTarget(userInfo: [:], userID: 7))
    }
}
