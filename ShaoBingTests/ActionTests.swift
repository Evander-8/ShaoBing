import XCTest
@testable import ShaoBing

final class ActionTests: XCTestCase {
    func testUnconfirmedResponse() {
        for html in ["<html></html>", "<form action='/login'><input type='password'></form>", "{}", "<div class='flash'>请先登录</div>"] {
            XCTAssertFalse(NativeHTML.submitResult(Data(html.utf8), status: 200, defaultSuccess: "完成").0, html)
        }
    }

    func testJubaopenBadgeComesFromTitleMarkup() throws {
        let html = """
        <ul><li class='post-item'><div class='post-title-row nb-editor-title-guard'>
        <a class='post-title' href='/topic/9'>最后一天！开聚！</a>
        <span class='jubaopen-title-badge'>聚宝盆</span><span class='resource_vote-rate'>100% 可用</span>
        </div></li><li class='post-item'><div class='post-title-row'>
        <a class='post-title' href='/topic/10'>聚宝盆怎么玩？</a>
        </div></li></ul>
        """
        let posts = try Community.parse(Data(html.utf8), at: Community.home).posts
        XCTAssertEqual(posts.map(\.statusTags), [["聚宝盆"], []])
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

    private func replyPage(marker: String = "", key: String = "") -> Data {
        Data("""
        <form action='/poll'><input type='hidden' name='_csrf' value='poll'></form>
        <form method='post' action='/reply_edit' class='ajax-reply-form'>
        <input type='hidden' name='_csrf' value='sample'><input type='hidden' name='topic_id' value='9'>
        <textarea name='body'></textarea><span class='muted private-replies-notice'>回帖仅本人和楼主可见</span>
        \(marker)\(key)<button type='submit'>回复</button></form>
        """.utf8)
    }

    private let key = "<input type='hidden' name='jubaopen_request_key' value='fixture'>"
    private let marker = """
    <div class='jubaopen-reply-notice card' data-jubaopen-reply data-paid='1' data-count='0'
         data-opens-at='4102444800' data-reply-url='/jubaopen_reply' data-status-url='/jubaopen_status?topic_id=9'>
    <p>本次回复投入 100 积分，获得一个抽奖机会；你已参与 0/3 次。本次参与后预计中奖率 1.56%。回帖删除不退款、不恢复次数，机会保留。</p></div>
    """

    func testReplyWithVerificationCannotPostDirectly() throws {
        let challenge = "<input type='hidden' name='human_verification_pow_challenge'><button type='button'>点击开始验证</button>"
        let page = replyPage(marker: challenge)
        let form = try XCTUnwrap(ReplyForm.parse(page, topicID: 9))
        XCTAssertTrue(form.requiresHumanVerification)
        XCTAssertNil(form.request(body: "Lao", confirmed: nil))
        let paid = try XCTUnwrap(ReplyForm.parse(replyPage(marker: marker + challenge, key: key), topicID: 9))
        XCTAssertNil(paid.request(body: "Lao", confirmed: paid.charge))
        let otherForm = Data("<form action='/login'>\(challenge)</form>".utf8) + replyPage()
        let ordinary = try XCTUnwrap(ReplyForm.parse(otherForm, topicID: 9))
        XCTAssertNotNil(ordinary.request(body: "普通回复", confirmed: nil))
    }

    func testInlineVerificationIsLimitedToStandardReplyForms() throws {
        let widget = "<div class='human-verification'><input type='hidden' name='human_verification_pow_challenge'></div>"
        let actions = "<div class='quick-reply-actions'><button type='submit'>回复</button></div>"
        for page in [replyPage(marker: widget), replyPage(marker: widget + actions), replyPage(marker: "<div>\(widget)</div>")] {
            let inline = try XCTUnwrap(ReplyForm.parse(page, topicID: 9))
            XCTAssertNil(inline.request(body: "回复", confirmed: nil))
            XCTAssertTrue(inline.supportsInlineVerification)
        }
        let paid = try XCTUnwrap(ReplyForm.parse(replyPage(marker: marker + widget + actions, key: key), topicID: 9))
        XCTAssertFalse(paid.supportsInlineVerification)
        let ordinary = try XCTUnwrap(ReplyForm.parse(replyPage(), topicID: 9))
        XCTAssertFalse(ordinary.supportsInlineVerification)
        let other = try XCTUnwrap(ReplyForm.parse(replyPage(marker: "<div class='cf-turnstile'></div>"), topicID: 9))
        XCTAssertTrue(other.requiresHumanVerification)
        XCTAssertFalse(other.supportsInlineVerification)
    }

    func testPaidReplyRequiresMatchingConfirmation() throws {
        let form = try XCTUnwrap(ReplyForm.parse(replyPage(marker: marker, key: key), topicID: 9))
        let charge = try XCTUnwrap(form.charge)
        XCTAssertEqual(charge.points, 100)
        XCTAssertEqual(charge.remaining, 3)
        XCTAssertTrue(form.notice.contains("1.56%"))
        XCTAssertTrue(form.privacy.contains("楼主"))
        XCTAssertNil(form.request(body: "[表情:1]", confirmed: nil))
        let request = try XCTUnwrap(form.request(body: "[表情:1]", confirmed: charge))
        XCTAssertEqual(request.path, "/jubaopen_reply")
        XCTAssertTrue(request.ajax)
        XCTAssertTrue(request.contentType.hasPrefix("multipart/form-data"))
        let body = String(decoding: request.body, as: UTF8.self)
        for (field, value) in [("_csrf", "sample"), ("topic_id", "9"), ("body", "[表情:1]"), ("jubaopen_request_key", "fixture"), ("jubaopen_confirm", "1")] {
            XCTAssertTrue(body.contains("name=\"\(field)\"\r\n\r\n\(value)\r\n"), field)
        }
        let updated = marker.replacingOccurrences(of: "100 积分", with: "120 积分")
        let changed = try XCTUnwrap(ReplyForm.parse(replyPage(marker: updated, key: key), topicID: 9))
        XCTAssertNil(changed.request(body: "回复", confirmed: charge))
        XCTAssertNil(form.request(body: "回复", confirmed: charge, now: Date(timeIntervalSince1970: 4102444800)))
    }

    func testPaidReplyCannotFallBackOnInvalidForm() {
        XCTAssertNil(ReplyForm.parse(replyPage(marker: marker), topicID: 9))
        XCTAssertNil(ReplyForm.parse(replyPage(key: key), topicID: 9))
        XCTAssertNil(ReplyForm.parse(replyPage(marker: marker, key: key), topicID: 10))
        for (from, to) in [("data-count='0'", "data-count='1'"), ("100 积分", "若干积分"), ("/jubaopen_reply", "/other"), ("data-paid='1'", ""), ("4102444800", "invalid")] {
            XCTAssertNil(ReplyForm.parse(replyPage(marker: marker.replacingOccurrences(of: from, with: to), key: key), topicID: 9), from)
        }
    }

    func testFreeAndClosedBasinRepliesUseNormalRoute() throws {
        for page in [replyPage(), replyPage(marker: marker.replacingOccurrences(of: "data-paid='1'", with: "data-paid='0'"), key: key), replyPage(marker: marker.replacingOccurrences(of: "4102444800", with: "1000"), key: key)] {
            let form = try XCTUnwrap(ReplyForm.parse(page, topicID: 9))
            XCTAssertNil(form.charge)
            let request = try XCTUnwrap(form.request(body: "test", confirmed: nil))
            XCTAssertEqual(request.path, "/reply_edit")
            XCTAssertFalse(String(decoding: request.body, as: UTF8.self).contains("jubaopen_confirm"))
        }
    }

    func testPaidReplyOnlyPostsOnceAndPassesServerTip() async throws {
        let form = try XCTUnwrap(ReplyForm.parse(replyPage(marker: marker, key: key), topicID: 9))
        let request = try XCTUnwrap(form.request(body: "[表情:1]", confirmed: form.charge))
        var calls = 0
        let result = await request.send { url, _, _, referer, ajax in
            calls += 1
            XCTAssertEqual(url.path, "/jubaopen_reply")
            XCTAssertEqual(referer?.path, "/topic/9")
            XCTAssertTrue(ajax)
            return (Data(#"{"ok":1,"tip":"已获得一次抽奖机会"}"#.utf8), url, 200)
        }
        XCTAssertTrue(result.posted)
        XCTAssertEqual(result.message, "已获得一次抽奖机会")
        XCTAssertEqual(calls, 1)
        let timeout = await request.send { _, _, _, _, _ in
            calls += 1
            throw URLError(.timedOut)
        }
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(timeout.needsVerification)
        XCTAssertFalse(timeout.posted)
        let redirect = await request.send { _, _, _, _, _ in
            (Data(#"{"ok":true}"#.utf8), Community.url("/topic/9"), 200)
        }
        XCTAssertTrue(redirect.needsVerification)
    }

    func testPaidReplyNeedsExplicitJSONConfirmation() {
        let url = Community.url("/jubaopen_reply")
        for html in ["<div class='alert'>投票已提交</div>", "<div data-jubaopen-reply>本次回复投入 100 积分</div>"] {
            let result = AccountSettingsService.replyResult(Data(html.utf8), location: url, status: 200, topicID: 9)
            XCTAssertFalse(result.0)
            XCTAssertTrue(result.1.contains("参与次数"))
        }
        let failure = Data(#"{"ok":0,"message":"积分不足"}"#.utf8)
        let denied = AccountSettingsService.replyResult(failure, location: url, status: 400, topicID: 9)
        XCTAssertFalse(denied.0)
        XCTAssertEqual(denied.1, "积分不足")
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
