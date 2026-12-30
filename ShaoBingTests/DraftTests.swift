import XCTest
@testable import ShaoBing

final class DraftTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let name = "DraftTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor func testOwnersTargetsOrderAndDeletion() async throws {
        let store = DraftStore(defaults: try isolatedDefaults())
        let targets: [DraftTarget] = [.newTopic, .reply(topicID: 3, replyID: nil), .reply(topicID: 3, replyID: 7),
                                      .reply(topicID: 4, replyID: 7), .editReply(7), .editTopic(7)]
        for target in targets {
            let draft = DraftSession(store: store)
            XCTAssertNil(draft.begin(userID: 1, target: target))
            draft.flush(DraftContent(body: "content"))
        }
        XCTAssertEqual(store.list(userID: 1).map(\.target), Array(targets.reversed()))
        let second = DraftSession(store: store)
        XCTAssertNil(second.begin(userID: 2, target: .editTopic(7)))
        second.flush(DraftContent(body: "other"))
        let newest = try XCTUnwrap(store.list(userID: 1).first)
        XCTAssertTrue(store.remove(newest))
        XCTAssertEqual(store.list(userID: 1).count, 5)
        XCTAssertEqual(store.list(userID: 2).first?.content.body, "other")
    }

    @MainActor func testSpecialOptionsRoundTripWithoutCodes() async throws {
        let defaults = try isolatedDefaults()
        var options = DraftOptions()
        options.specialType = "virtual_card"
        options.cardName = "月卡"
        options.cardAutoReplyContent = "已收到"
        options.pollEnabled = true
        options.pollOptions = ["甲", "乙"]
        options.redPacketCount = "18"
        options.jubaopenDays = "3"
        options.lotteryPrizes = [DraftPrize(name: "礼品", type: "code", quantity: "2", value: "sensitive-code"),
                                 DraftPrize(name: "积分", type: "points", quantity: "1", value: "30")]
        let draft = DraftSession(store: DraftStore(defaults: defaults))
        draft.begin(userID: 9, target: .newTopic)
        draft.flush(DraftContent(title: "标题", body: "正文", forumID: "8", privateReplies: true, replyOrder: "1", options: options))
        let data = try XCTUnwrap(defaults.data(forKey: DraftTarget.newTopic.key(userID: 9)))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("sensitive-code"))
        XCTAssertFalse(text.contains("cardValues"))
        let restored = DraftSession(store: DraftStore(defaults: defaults))
        let saved = try XCTUnwrap(restored.begin(userID: 9, target: .newTopic))
        XCTAssertEqual(saved.replyOrder, "1")
        XCTAssertEqual(saved.forumID, "8")
        XCTAssertTrue(saved.privateReplies)
        options.lotteryPrizes[0].value = ""
        XCTAssertEqual(saved.options, options)
    }

    @MainActor func testDebounceFlushDeduplicateAndSubmit() async throws {
        let store = DraftStore(defaults: try isolatedDefaults())
        let draft = DraftSession(store: store)
        let target = DraftTarget.reply(topicID: 9, replyID: 90)
        draft.begin(userID: 42, target: target, context: DraftContext(floor: 3, replyAuthor: "张三"))
        draft.schedule(DraftContent(body: "first"))
        let last = DraftContent(body: "last")
        draft.schedule(last)
        XCTAssertTrue(store.list(userID: 42).isEmpty)
        try await Task.sleep(for: .milliseconds(650))
        let entry = try XCTUnwrap(store.list(userID: 42).first)
        XCTAssertEqual(entry.content, last)
        XCTAssertEqual(entry.context.replyAuthor, "张三")
        draft.flush(last)
        XCTAssertEqual(store.list(userID: 42).first?.updatedAt, entry.updatedAt)
        let reopened = DraftSession(store: store)
        XCTAssertEqual(reopened.begin(userID: 42, target: target, context: DraftContext(floor: 4)), last)
        reopened.schedule(DraftContent(body: "pending"))
        reopened.submitted()
        reopened.flush(last)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(store.list(userID: 42).isEmpty)
    }

    @MainActor func testStaleEditorsNeverOverwriteOrClearOtherRevisions() async throws {
        let store = DraftStore(defaults: try isolatedDefaults())
        let first = DraftSession(store: store)
        let second = DraftSession(store: store)
        first.begin(userID: 5, target: .newTopic)
        first.flush(DraftContent(title: "A"))
        let old = try XCTUnwrap(store.list(userID: 5).first)
        second.begin(userID: 5, target: .newTopic)
        second.flush(DraftContent(title: "B"))
        first.flush(DraftContent(title: "C"))
        first.submitted()
        XCTAssertFalse(store.remove(old))
        XCTAssertEqual(store.list(userID: 5).first?.content.title, "B")
    }

    @MainActor func testUnmodifiedEditAndChangedServerOriginal() async throws {
        let store = DraftStore(defaults: try isolatedDefaults())
        let original = DraftContent(body: "original")
        let first = DraftSession(store: store)
        first.begin(userID: 7, target: .editReply(2), original: original)
        first.flush(original)
        XCTAssertTrue(store.list(userID: 7).isEmpty)
        let change = DraftContent(body: "edited")
        first.flush(change)
        let reopened = DraftSession(store: store)
        let newer = DraftContent(body: "server updated")
        XCTAssertNil(reopened.begin(userID: 7, target: .editReply(2), original: newer))
        reopened.flush(newer)
        XCTAssertEqual(store.list(userID: 7).first?.content, change)
        XCTAssertEqual(reopened.acceptRecovery(), change)
        reopened.flush(newer)
        XCTAssertTrue(store.list(userID: 7).isEmpty)
    }

    @MainActor func testLegacyRequiresDeliberateClaimOnMatchingEmptyEditor() async throws {
        let defaults = try isolatedDefaults()
        defaults.set("旧回复", forKey: "replyDraft_5_8")
        defaults.set(["replyDraft_5_8", "replyDraft_2_0"], forKey: "replyDraftOrder")
        defaults.set(Data(#"{"forumID":"3","title":"旧主题","body":"正文","privateReplies":true}"#.utf8), forKey: "topicComposerDraft")
        let store = DraftStore(defaults: defaults)
        let first = DraftSession(store: store)
        XCTAssertNil(first.begin(userID: 7, target: .reply(topicID: 5, replyID: 42), context: DraftContext(floor: 8)))
        XCTAssertTrue(store.list(userID: 7).isEmpty)
        XCTAssertNil(first.claimLegacy(over: DraftContent(body: "正在写")))
        XCTAssertEqual(first.claimLegacy(over: DraftContent())?.body, "旧回复")
        XCTAssertEqual(defaults.stringArray(forKey: "replyDraftOrder"), ["replyDraft_2_0"])
        let second = DraftSession(store: store)
        XCTAssertNil(second.begin(userID: 8, target: .newTopic))
        XCTAssertEqual(second.claimLegacy(over: DraftContent())?.title, "旧主题")
        XCTAssertEqual(store.list(userID: 7).count, 1)
    }

    @MainActor func testPrivateModeAndMissingAccountLeaveSavedDataAlone() async throws {
        let defaults = try isolatedDefaults()
        let store = DraftStore(defaults: defaults)
        let saved = DraftSession(store: store)
        saved.begin(userID: 3, target: .newTopic)
        saved.flush(DraftContent(body: "existing"))
        for uid in [nil, 0, 3] as [Int?] {
            let draft = DraftSession(store: store)
            XCTAssertNil(draft.begin(userID: uid, target: .newTopic, incognito: uid == 3))
            draft.flush(DraftContent(body: "private"))
            draft.submitted()
        }
        defaults.set(true, forKey: "incognitoMode")
        saved.flush(DraftContent(body: "after change"))
        defaults.set(false, forKey: "incognitoMode")
        XCTAssertEqual(store.list(userID: 3).first?.content.body, "existing")
        XCTAssertTrue(store.list(userID: 0).isEmpty)
    }

    @MainActor func testClearingReopenedTopicIgnoresRegeneratedLotteryDate() async throws {
        let store = DraftStore(defaults: try isolatedDefaults())
        var original = DraftContent(options: DraftOptions())
        let draft = DraftSession(store: store)
        draft.begin(userID: 1, target: .newTopic, original: original)
        var written = original
        written.title = "title"
        draft.flush(written)
        original.options?.lotteryDrawAt = Date(timeIntervalSince1970: 123)
        let reopened = DraftSession(store: store)
        var content = try XCTUnwrap(reopened.begin(userID: 1, target: .newTopic, original: original))
        content.title = "  "
        reopened.flush(content)
        XCTAssertTrue(store.list(userID: 1).isEmpty)
    }

    @MainActor func testDamagedRecordDoesNotEraseOtherDraftsOrGetOverwritten() async throws {
        let defaults = try isolatedDefaults()
        let store = DraftStore(defaults: defaults)
        let key = DraftTarget.newTopic.key(userID: 3)
        defaults.set(Data([0xff]), forKey: key)
        let draft = DraftSession(store: store)
        XCTAssertNil(draft.begin(userID: 3, target: .newTopic))
        draft.flush(DraftContent(body: "new"))
        let other = DraftSession(store: store)
        other.begin(userID: 3, target: .editReply(3))
        other.flush(DraftContent(body: "normal"))
        XCTAssertEqual(store.list(userID: 3).first?.content.body, "normal")
        XCTAssertEqual(defaults.data(forKey: key), Data([0xff]))
    }
}
