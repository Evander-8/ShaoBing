import XCTest
@testable import ShaoBing

final class TopicActivityTests: XCTestCase {
    private func parse(_ cards: String) throws -> [TopicActivity] {
        let html = """
        <h1 class='post-content-title'>测试</h1><ul class='topic-post-list'>
        <li class='post-item'><div class='nb-editor-post-content'>正文</div>
        <div class='post-footer-content'>\(cards)</div></li>
        <li class='post-item'><div class='post-footer-content'><section class='red-packet-card'></section></div></li></ul>
        """
        return try Community.parseTopic(Data(html.utf8), at: Community.url("/topic/9"), requestedPage: 1).activities
    }

    func testReplyRewardBelongsToItsOwnFloor() throws {
        let note = "红包 110 积分，扣税 3 积分，到账 107 积分"
        let badge = """
        <span class='red-packet-reply-reward' aria-label='\(note)'><span class='red-packet-reply-gift'></span>
        <span class='red-packet-reply-points'>+107</span><span class='red-packet-reply-tooltip'>\(note)</span></span>
        """
        func parseReplies(_ reward: String) throws -> [TopicReply] {
            let html = """
            <h1 class='post-content-title'>测试</h1><ul class='topic-post-list'><li class='post-item'>主帖</li>
            <li class='post-item' data-floor='1'><a class='post-author'>甲</a><div class='post-ops'>\(reward)<span class='donate-reaction-count'>2</span></div></li>
            <li class='post-item' data-floor='2'><a class='post-author'>乙</a><div class='nb-editor-post-content'>\(badge)</div></li>
            <li class='post-item' data-floor='3' data-quote-threads-parent-floor='1'><a class='post-author'>丙</a>
            <div class='post-ops'><span class='red-packet-reply-reward'><span class='red-packet-reply-points'>+67</span></span></div></li></ul>
            """
            return try Community.parseTopic(Data(html.utf8), at: Community.url("/topic/9"), requestedPage: 1).replies
        }
        let replies = try parseReplies(badge)
        XCTAssertEqual(replies.map(\.floor), [1, 2, 3])
        XCTAssertEqual(replies.first?.likes, 2)
        XCTAssertEqual(replies.map { $0.reward?.points }, [107, nil, 67])
        XCTAssertEqual(replies.first?.reward?.detail, note)
        XCTAssertNil(try parseReplies("").first?.reward)
    }

    func testPacketDetailsBelongToMainPostOnly() throws {
        for title in ["随机红包", "讨论红包"] {
            let cards = try parse("""
            <section class='red-packet-card is-exhausted'><header><div><strong>\(title)</strong><span>已领完</span></div><b>剩余红包 0 份</b></header>
            <div class='red-packet-card-grid'><div><span>剩余积分</span><strong>0</strong><small>共 500 积分</small></div></div><p>楼主不能领取。</p></section>
            """)
            XCTAssertEqual(cards.count, 1)
            let card = try XCTUnwrap(cards.first)
            XCTAssertEqual(card.title, title)
            XCTAssertEqual(card.status, "已领完")
            XCTAssertEqual(card.summary, "剩余红包 0 份")
            XCTAssertEqual(card.rows.first?.note, "共 500 积分")
            XCTAssertEqual(card.notes, ["楼主不能领取。"])
        }
    }

    private let resource = """
    <section class='resource_vote-card'><div class='resource_vote-head'><strong>资源 / 福利可用性</strong><span>7 人已投票</span></div>
    <div class='resource_vote-labels'><span><strong>7 票</strong><span>可用</span></span><strong>投票统计 100%可用</strong><span><strong>0 票</strong><span>不可用</span></span></div>
    <form method='post' action='/resource_vote_submit'><input type='hidden' name='_csrf' value='fixture'><input type='hidden' name='topic_id' value='9'>
    <fieldset><label><input type='radio' name='choice' value='1'><span>可用</span></label><label><input type='radio' name='choice' value='0'><span>不可用</span></label></fieldset>
    <button type='submit'>提交投票</button></form></section>
    """

    func testLotteryAndAvailabilityCanCoexist() throws {
        let cards = try parse("""
        <section class='community-lottery-card is-drawn'><header><div><b>抽奖帖</b><span>回复满 5 字</span></div><div><strong>已开奖</strong><em>47 人参与</em></div></header>
        <ul class='community-lottery-prizes'><li><strong>兑换码</strong><span>100 份</span></li></ul>
        <div class='community-lottery-condition'>满 500 人自动开奖</div><div class='community-lottery-winners'><ul><li><a>甲</a><span>兑换码</span></li></ul></div></section>
        \(resource)
        """)
        XCTAssertEqual(cards.map(\.kind), [.lottery, .resource])
        XCTAssertEqual(cards.first?.rows.first?.value, "100 份")
        XCTAssertEqual(cards.first?.records.first?.label, "甲")
        let card = try XCTUnwrap(cards.last)
        XCTAssertEqual(card.rows.map(\.value), ["7 票", "0 票"])
        let vote = try XCTUnwrap(card.ballot)
        XCTAssertNil(vote.fields(selection: [], reason: ""))
        XCTAssertNil(vote.fields(selection: ["1", "0"], reason: ""))
        XCTAssertEqual(vote.fields(selection: ["0"], reason: "")?.last?.1, "0")
    }

    func testReadOnlyVoteAndWrongTopicCannotSubmit() throws {
        for html in [resource.replacingOccurrences(of: "<form ", with: "<div class='resource_vote-status'>你已投票，提交后不可修改。</div><form "),
                     resource.replacingOccurrences(of: "<fieldset>", with: "<fieldset disabled>"),
                     resource.replacingOccurrences(of: "value='9'", with: "value='8'"),
                     resource.replacingOccurrences(of: "type='submit'", with: "type='submit' disabled"),
                     resource.replacingOccurrences(of: "/resource_vote_submit", with: "/other")] {
            let card = try XCTUnwrap(parse(html).first)
            XCTAssertNil(card.ballot)
            XCTAssertEqual(card.rows.count, 2)
        }
    }

    func testAnonymousSingleChoicePoll() throws {
        let html = """
        <section class='poll-card poll-voting-view' id='poll-result-283'>
        <div class='poll-head'><div class='poll-head-title'><strong>帖子投票</strong><span class='poll-status'>单选投票 · 匿名投票不回帖 · 请选择一项进行投票 · 剩余 3 次操作</span></div><span class='poll-status-badge'>进行中</span></div>
        <form class='poll-form' method='post' action='/poll_vote'><input type='hidden' name='_csrf' value='fixture'><input type='hidden' name='poll_id' value='283'><input type='hidden' name='poll_initial' value=''>
        <div class='poll-body'><label class='poll-option-row'><input type='radio' name='option_ids[]' value='1293'><span class='poll-option-mark'></span><span class='poll-option-text'>在家窝着过</span></label>
        <label class='poll-option-row'><input type='radio' name='option_ids[]' value='1294'><span class='poll-option-mark'></span><span class='poll-option-text'>出去聚会过</span></label></div>
        <div class='poll-foot'><div class='poll-foot-main'><span>15 人参与</span><span>截止时间：01月09日 20:35</span></div>
        <div class='poll-foot-actions'><button type='submit' name='poll_action' value='save' data-poll-save>立即投票</button><a href='/topic/9?poll_view=results#poll-result-283'>查看结果</a></div></div></form></section>
        """
        let card = try XCTUnwrap(parse(html).first)
        XCTAssertTrue(card.resultsAvailable)
        XCTAssertEqual(card.summary, "15 人参与 · 截止时间：01月09日 20:35")
        XCTAssertTrue(card.notes.first?.contains("匿名投票不回帖") == true)
        let vote = try XCTUnwrap(card.ballot)
        XCTAssertFalse(vote.multiple)
        XCTAssertFalse(vote.requiresReason)
        XCTAssertNil(vote.fields(selection: ["1293", "1294"], reason: ""))
        let fields = try XCTUnwrap(vote.fields(selection: ["1294"], reason: ""))
        XCTAssertFalse(fields.contains { $0.0 == "poll_reason" })
        XCTAssertEqual(fields.first { $0.0 == "option_ids[]" }?.1, "1294")
        let exhausted = try XCTUnwrap(parse(html.replacingOccurrences(of: "剩余 3", with: "剩余 0")).first)
        XCTAssertNil(exhausted.ballot)
        XCTAssertTrue(exhausted.resultsAvailable)
    }

    func testPollResultProportions() throws {
        let card = try XCTUnwrap(parse("""
        <section class='poll-card poll-results-view'><div class='poll-head'><div class='poll-head-title'><strong>帖子投票</strong></div></div>
        <div class='poll-option-row'><span class='poll-option-text'>在家窝着过</span><span class='poll-bar' role='progressbar' aria-valuenow='93'></span><span class='poll-result-count'><strong>93%</strong><span>(14 票)</span></span></div></section>
        """).first)
        XCTAssertNil(card.ballot)
        XCTAssertEqual(card.rows.first?.percentage, 93)
        XCTAssertEqual(card.rows.first?.value, "93%(14 票)")
    }

    func testPollRequiresReasonAndOnlyAcceptsListedOptions() throws {
        let html = """
        <section class='poll-card poll-voting-view'><div class='poll-head'><strong>帖子投票</strong><span class='poll-status-badge'>进行中</span></div>
        <form method='post' action='/poll_vote'><input type='hidden' name='_csrf' value='fixture'><input type='hidden' name='poll_id' value='7'>
        <input type='hidden' name='poll_initial' value=''><input type='hidden' name='poll_reason'>
        <label class='poll-option-row'><input type='checkbox' name='option_ids[]' value='5'><span class='poll-option-text'>甲</span></label>
        <label class='poll-option-row'><input type='checkbox' name='option_ids[]' value='6'><span class='poll-option-text'>乙</span></label>
        <button type='submit' name='poll_action' value='save'>投票</button></form></section>
        """
        let finished = try XCTUnwrap(parse(html.replacingOccurrences(of: "进行中", with: "已截止")).first)
        XCTAssertNil(finished.ballot)
        XCTAssertEqual(finished.rows.map(\.label), ["甲", "乙"])
        let card = try XCTUnwrap(parse(html).first)
        let vote = try XCTUnwrap(card.ballot)
        XCTAssertNil(vote.fields(selection: ["5"], reason: "太 短"))
        XCTAssertNil(vote.fields(selection: ["99"], reason: "这是投票理由"))
        let fields = try XCTUnwrap(vote.fields(selection: ["5", "6"], reason: "这是投票理由"))
        XCTAssertEqual(fields.filter { $0.0 == "option_ids[]" }.map { $0.1 }, ["5", "6"])
    }
}
