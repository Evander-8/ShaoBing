import XCTest
@testable import ShaoBing

final class ActionTests: XCTestCase {
    func testUnconfirmedResponse() {
        for html in ["<html></html>", "<form action='/login'><input type='password'></form>", "{}", "<div class='flash'>请先登录</div>"] {
            XCTAssertFalse(NativeHTML.submitResult(Data(html.utf8), status: 200, defaultSuccess: "完成").0, html)
        }
    }

    func testTopicAndDeleteQuote() throws {
        let base = ["_csrf": "sample", "operation_key": "fixture", "topic_id": "9", "content_id": "9", "content_type": "topic", "quoted_cost": "5"]
        func parse(_ fields: [String:String]) throws -> TopicDetail {
            let input = fields.map { "<input type='hidden' name='\($0.key)' value='\($0.value)'>" }.joined()
            let html = "<h1 class='post-content-title'>测试</h1><ul class='topic-post-list'><li class='post-item'><form action='/sb_limit_edit_time_delete'>\(input)</form></li><li class='post-item' id='reply-71' data-floor='4' data-quote-threads-parent-floor='1'><a class='post-author'>甲</a></li></ul>"
            return try Community.parseTopic(Data(html.utf8), at: Community.url("/topic/9"), requestedPage: 1)
        }
        let page = try parse(base)
        XCTAssertEqual(page.replies.first?.parentFloor, 1)
        XCTAssertEqual(page.deleteForm?.quotedCost, 5)
        for key in base.keys {
            var fields = base
            fields[key] = nil
            XCTAssertNil(try parse(fields).deleteForm, key)
        }
        for (key, value) in [("quoted_cost", "-1"), ("quoted_cost", "免费"), ("content_id", "12"), ("topic_id", "17")] {
            var fields = base
            fields[key] = value
            XCTAssertNil(try parse(fields).deleteForm, key)
        }
    }

    func testExplicitOutcome() {
        let ok = Data(#"{"ok":true}"#.utf8)
        XCTAssertTrue(NativeHTML.submitResult(ok, status: 200, defaultSuccess: "完成").0)
        XCTAssertFalse(NativeHTML.submitResult(ok, status: 401, defaultSuccess: "完成").0)
        XCTAssertFalse(NativeHTML.submitResult(Data(#"{"ok":false}"#.utf8), status: 200, defaultSuccess: "完成").0)
    }

    func testReplyOutcomeWithRedPacketNotice() {
        let topicWithReplyAndAlert = Data("""
        <h1 class='post-content-title'>测试</h1>
        <div class='alert'>发帖人不能领取自己的红包。</div>
        <ul class='topic-post-list'>
          <li class='post-item' id='post-10'></li>
          <li class='post-item' id='post-71' data-floor='36'><a class='post-author'>甲</a></li>
        </ul>
        """.utf8)
        let topicWithFlash = Data("""
        <h1 class='post-content-title'>测试</h1>
        <script>window.__pageFlash = "发帖人不能领取自己的红包。";</script>
        <ul class='topic-post-list'>
          <li class='post-item' id='post-10'></li>
        </ul>
        """.utf8)
        let topicWithError = Data("""
        <h1 class='post-content-title'>测试</h1>
        <div class='flash-error'>回复过于频繁</div>
        """.utf8)

        let anchored = AccountSettingsService.replyResult(
            topicWithReplyAndAlert,
            location: Community.url("/topic/9#post-71"),
            status: 200,
            topicID: 9
        )
        XCTAssertTrue(anchored.0)
        XCTAssertEqual(anchored.1, "回复已发布（发帖人不能领取自己的红包。）")

        let flashed = AccountSettingsService.replyResult(
            topicWithFlash,
            location: Community.url("/topic/9"),
            status: 200,
            topicID: 9
        )
        XCTAssertTrue(flashed.0)
        XCTAssertEqual(flashed.1, "回复已发布（发帖人不能领取自己的红包。）")

        let staticAlertOnly = AccountSettingsService.replyResult(
            topicWithReplyAndAlert,
            location: Community.url("/topic/9"),
            status: 200,
            topicID: 9
        )
        XCTAssertFalse(staticAlertOnly.0)

        let errored = AccountSettingsService.replyResult(
            topicWithError,
            location: Community.url("/topic/9"),
            status: 200,
            topicID: 9
        )
        XCTAssertFalse(errored.0)
        XCTAssertEqual(errored.1, "回复过于频繁")
    }
}
