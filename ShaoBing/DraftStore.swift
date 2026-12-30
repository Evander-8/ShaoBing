import Foundation
import Observation
import CryptoKit

enum DraftTarget: Codable, Equatable {
    case newTopic
    case reply(topicID: Int, replyID: Int?)
    case editTopic(Int)
    case editReply(Int)

    var valid: Bool {
        switch self {
        case .newTopic: true
        case let .reply(topicID, replyID): topicID > 0 && (replyID ?? 1) > 0
        case let .editTopic(id), let .editReply(id): id > 0
        }
    }

    static func prefix(_ userID: Int) -> String { "composerDraft.v1.\(userID)." }

    func key(userID: Int) -> String {
        let prefix = Self.prefix(userID)
        switch self {
        case .newTopic: return prefix + "new"
        case let .reply(topicID, replyID): return prefix + "reply.\(topicID).\(replyID ?? 0)"
        case let .editTopic(id): return prefix + "editTopic.\(id)"
        case let .editReply(id): return prefix + "editReply.\(id)"
        }
    }
}

struct DraftContext: Codable {
    var topicTitle = ""
    var topicAuthor = ""
    var forumID = 1
    var floor = 0
    var replyAuthor = ""
}

struct DraftPrize: Codable, Equatable {
    var name: String
    var type: String
    var quantity: String
    var value: String
}

struct DraftOptions: Codable, Equatable {
    var specialType = ""
    var pollEnabled = false
    var pollAllowMultiple = "0"
    var pollMaxChoices = "2"
    var pollCloseDays = "7"
    var pollAutoReply = "0"
    var pollOptions = ["", ""]
    var lotteryDrawAt = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    var lotteryParticipantTarget = ""
    var lotteryMinReplyChars = "5"
    var lotteryCaptchaRequired = true
    var lotteryPrizes: [DraftPrize] = []
    var jubaopenDays = "1"
    var redPacketType = "discussion"
    var redPacketApprovalCondition = ""
    var redPacketSettlementDays = "3"
    var redPacketCount = "5"
    var redPacketFixedAmount = "50"
    var redPacketTotalAmount = "500"
    var cardName = ""
    var cardCurrency = "points"
    var cardPrice = "50"
    var cardLimit = "1"
    var cardAutoReply = false
    var cardAutoReplyContent = ""
}

struct DraftContent: Codable, Equatable {
    var title = ""
    var body = ""
    var forumID = "1"
    var privateReplies = false
    var replyOrder = ""
    var options: DraftOptions?

    fileprivate var sanitized: Self {
        guard var options else { return self }
        for i in options.lotteryPrizes.indices where !["points", "wallet"].contains(options.lotteryPrizes[i].type) {
            options.lotteryPrizes[i].value = ""
        }
        var content = self
        content.options = options
        return content
    }

    fileprivate var fingerprint: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(self) else { return nil }
        return Data(SHA256.hash(data: bytes))
    }
}

struct ComposerDraft: Codable, Identifiable {
    let id: UUID
    let userID: Int
    let target: DraftTarget
    let context: DraftContext
    let content: DraftContent
    let updatedAt: Date
    let originalFingerprint: Data?
}

@MainActor struct DraftStore {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    fileprivate var incognito: Bool { defaults.bool(forKey: "incognitoMode") }

    private func decode(key: String, userID: Int) -> ComposerDraft? {
        guard let data = defaults.data(forKey: key),
              let entry = try? JSONDecoder().decode(ComposerDraft.self, from: data),
              entry.userID == userID, entry.target.valid, entry.target.key(userID: userID) == key else { return nil }
        return entry
    }

    func list(userID: Int) -> [ComposerDraft] {
        guard userID > 0, !incognito else { return [] }
        let prefix = DraftTarget.prefix(userID)
        return defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }
            .compactMap { decode(key: $0, userID: userID) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    fileprivate func read(_ target: DraftTarget, userID: Int) -> ComposerDraft? {
        decode(key: target.key(userID: userID), userID: userID)
    }

    fileprivate func save(_ entry: ComposerDraft, replacing revision: UUID?) -> Bool {
        let key = entry.target.key(userID: entry.userID)
        guard !incognito, entry.userID > 0, entry.target.valid,
              revision == read(entry.target, userID: entry.userID)?.id,
              revision != nil || defaults.object(forKey: key) == nil,
              let data = try? JSONEncoder().encode(entry) else { return false }
        defaults.set(data, forKey: key)
        return defaults.data(forKey: key) == data
    }

    func remove(_ entry: ComposerDraft) -> Bool {
        guard !incognito, entry.userID > 0, read(entry.target, userID: entry.userID)?.id == entry.id else { return false }
        defaults.removeObject(forKey: entry.target.key(userID: entry.userID))
        return true
    }
}

@MainActor @Observable final class DraftSession {
    private let store: DraftStore
    private var userID: Int?
    private var target: DraftTarget?
    private var context = DraftContext()
    private var original = DraftContent()
    private var fingerprint: Data?
    private var saved: ComposerDraft?
    private var privateMode = false
    private var finished = false
    private var legacyKey: String?
    @ObservationIgnored private var pending: Task<Void, Never>?
    private(set) var needsConfirmation = false
    private(set) var warning: String?

    init(store: DraftStore) { self.store = store }
    convenience init() { self.init(store: DraftStore()) }

    var enabled: Bool { (userID ?? 0) > 0 && !privateMode && warning == nil && !finished }
    var hasLegacy: Bool { enabled && saved == nil && legacyKey != nil }
    func isOriginal(_ content: DraftContent) -> Bool {
        var comparable = content
        if case .newTopic = target, comparable.options?.specialType != "lottery", let date = original.options?.lotteryDrawAt {
            comparable.options?.lotteryDrawAt = date
        }
        return comparable == original
    }

    func matches(userID: Int?, incognito: Bool) -> Bool {
        target != nil && self.userID == userID && incognito == privateMode && !finished
    }

    @discardableResult
    func begin(userID: Int?, target: DraftTarget, context: DraftContext = DraftContext(),
               original: DraftContent = DraftContent(), incognito: Bool = false) -> DraftContent? {
        guard self.target == nil else { return nil }
        self.target = target
        self.userID = userID
        self.context = context
        self.original = original
        privateMode = incognito || store.incognito
        guard let userID, userID > 0, !privateMode else { return nil }
        guard target.valid else { warning = "无法识别草稿目标，本次修改无法自动保存。"; return nil }
        switch target {
        case .editReply, .editTopic: fingerprint = original.fingerprint
        case .newTopic: legacyKey = "topicComposerDraft"
        case let .reply(topicID, replyID):
            if replyID == nil || context.floor > 0 { legacyKey = "replyDraft_\(topicID)_\(context.floor)" }
        }
        if let key = legacyKey, store.defaults.object(forKey: key) == nil { legacyKey = nil }
        saved = store.read(target, userID: userID)
        guard let saved else {
            if store.defaults.object(forKey: target.key(userID: userID)) != nil {
                warning = "草稿无法读取，原数据已保留。本次修改请手动复制。"
            }
            return nil
        }
        needsConfirmation = saved.originalFingerprint != fingerprint && saved.content != original
        return needsConfirmation ? nil : saved.content
    }

    func acceptRecovery() -> DraftContent? {
        guard enabled, needsConfirmation else { return nil }
        needsConfirmation = false
        return saved?.content
    }

    func claimLegacy(over current: DraftContent) -> DraftContent? {
        guard hasLegacy, !store.incognito, current == original, let key = legacyKey else { return nil }
        var content = original
        if key == "topicComposerDraft" {
            struct Legacy: Decodable { let forumID, title, body: String; let privateReplies: Bool }
            guard let data = store.defaults.data(forKey: key), let old = try? JSONDecoder().decode(Legacy.self, from: data) else { return nil }
            content.title = old.title
            content.body = old.body
            content.forumID = old.forumID
            content.privateReplies = old.privateReplies
        } else {
            guard let text = store.defaults.string(forKey: key) else { return nil }
            content.body = text
        }
        flush(content)
        guard saved?.content == content else { return nil }
        store.defaults.removeObject(forKey: key)
        if let order = store.defaults.stringArray(forKey: "replyDraftOrder"), order.contains(key) {
            store.defaults.set(order.filter { $0 != key }, forKey: "replyDraftOrder")
        }
        legacyKey = nil
        return content
    }

    func schedule(_ content: DraftContent) {
        pending?.cancel()
        guard enabled, !needsConfirmation, !store.incognito else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.flush(content)
        }
    }

    func flush(_ content: DraftContent) {
        pending?.cancel()
        pending = nil
        guard enabled, !needsConfirmation, !store.incognito, let userID, userID > 0, let target else { return }
        let content = content.sanitized
        guard content != saved?.content else { return }
        var comparable = content
        if fingerprint == nil {
            comparable.title = content.title.trimmingCharacters(in: .whitespacesAndNewlines)
            comparable.body = content.body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if isOriginal(comparable) {
            guard let saved else { return }
            if store.remove(saved) { self.saved = nil } else { conflict() }
            return
        }
        let next = ComposerDraft(id: UUID(), userID: userID, target: target, context: context,
                                 content: content, updatedAt: .now, originalFingerprint: fingerprint)
        if store.save(next, replacing: saved?.id) { saved = next } else { conflict() }
    }

    private func conflict() { warning = "无法保存草稿，可能已在其他窗口修改。请先复制本次内容。" }

    func submitted() {
        pending?.cancel()
        if enabled, !needsConfirmation, let saved { _ = store.remove(saved) }
        finished = true
    }
}
