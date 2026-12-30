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
}
