import Foundation
import Observation

@Observable final class Library {
    private let defaults: UserDefaults
    private let writes = DispatchQueue(label: "ShaoBing.library", qos: .utility)
    private(set) var activeUserID: Int?
    private var savedIDs: Set<Int> = []
    private(set) var saved: [Post] = []
    private(set) var recent: [Post] = []
    private(set) var readIDs: Set<Int> = []
    private var readOrder: [Int] = []
    private(set) var mutedKeywords: [String]
    private(set) var searchHistory: [String] = []

    var isIncognito: Bool { defaults.bool(forKey: "incognitoMode") }

    init(defaults: UserDefaults = .standard, userID: Int? = nil) {
        self.defaults = defaults
        mutedKeywords = defaults.stringArray(forKey: "mutedKeywords") ?? []
        activeUserID = userID.flatMap { $0 > 0 ? $0 : nil }
        loadAccountData()
    }

    private func scopedKey(_ base: String) -> String {
        guard let uid = activeUserID else { return base }
        return "\(base).u\(uid)"
    }

    private func loadAccountData() {
        func read<T: Decodable>(_ key: String, as type: T.Type) -> T? {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? NativeHTML.decodeJSON(type, from: data)
        }
        let bookmarks = read(scopedKey("saved"), as: [Post].self) ?? []
        saved = bookmarks
        savedIDs = Set(bookmarks.map(\.id))
        let history = read(scopedKey("recent"), as: [Post].self) ?? []
        recent = history
        let reads = read(scopedKey("readOrder"), as: [Int].self) ?? history.map(\.id)
        readOrder = reads
        readIDs = Set(reads)
        searchHistory = defaults.stringArray(forKey: scopedKey("searchHistory")) ?? []
    }

    func selectAccount(_ userID: Int?) {
        let normalized = userID.flatMap { $0 > 0 ? $0 : nil }
        guard normalized != activeUserID else { return }
        writes.sync {}
        activeUserID = normalized
        loadAccountData()
    }

    func contains(_ post: Post) -> Bool {
        savedIDs.contains(post.id)
    }

    func isRead(_ postID: Int) -> Bool {
        readIDs.contains(postID)
    }

    func toggle(_ post: Post) {
        if savedIDs.insert(post.id).inserted {
            saved.insert(post, at: 0)
        } else {
            savedIDs.remove(post.id)
            saved.removeAll { $0.id == post.id }
        }
        persistCodable(saved, key: scopedKey("saved"))
    }

    func visit(_ post: Post) {
        guard !isIncognito else { return }
        if readIDs.insert(post.id).inserted {
            readOrder.insert(post.id, at: 0)
            if readOrder.count > 500 {
                let removed = readOrder.removeLast()
                readIDs.remove(removed)
            }
            persistCodable(readOrder, key: scopedKey("readOrder"))
        }
        if recent.first?.id != post.id {
            recent.removeAll { $0.id == post.id }
            recent.insert(post, at: 0)
            if recent.count > 120 { recent.removeLast() }
            persistCodable(recent, key: scopedKey("recent"))
        }
    }

    func addMutedKeyword(_ raw: String) {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !mutedKeywords.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return }
        mutedKeywords.append(word)
        defaults.set(mutedKeywords, forKey: "mutedKeywords")
    }

    func removeMutedKeyword(_ word: String) {
        mutedKeywords.removeAll { $0 == word }
        defaults.set(mutedKeywords, forKey: "mutedKeywords")
    }

    func recordSearch(_ raw: String) {
        guard !isIncognito else { return }
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searchHistory.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        searchHistory.insert(term, at: 0)
        if searchHistory.count > 20 { searchHistory.removeLast(searchHistory.count - 20) }
        defaults.set(searchHistory, forKey: scopedKey("searchHistory"))
    }

    func removeSearch(_ term: String) {
        searchHistory.removeAll { $0 == term }
        defaults.set(searchHistory, forKey: scopedKey("searchHistory"))
    }

    func clearSearchHistory() {
        searchHistory = []
        defaults.removeObject(forKey: scopedKey("searchHistory"))
    }

    func clearHistory() {
        recent = []
        persistCodable([Post](), key: scopedKey("recent"))
    }

    func clearReadMarks() {
        readIDs = []
        readOrder = []
        persistCodable([Int](), key: scopedKey("readOrder"), removeIfEmpty: false)
        let progressKey = "readProgress.\(activeUserID.map(String.init) ?? "guest")"
        defaults.removeObject(forKey: progressKey)
        if activeUserID == nil {
            defaults.removeObject(forKey: "readProgress")
            defaults.removeObject(forKey: "readProgressPages")
            defaults.removeObject(forKey: "readProgressOrder")
        }
    }

    private func persistCodable<T: Encodable>(_ value: T, key: String, removeIfEmpty: Bool = true) {
        let isEmptyCollection: Bool = {
            guard removeIfEmpty else { return false }
            if let a = value as? [Post] { return a.isEmpty }
            if let a = value as? [Int] { return a.isEmpty }
            return false
        }()
        writes.async { [defaults] in
            if isEmptyCollection {
                defaults.removeObject(forKey: key)
            } else if let data = try? NativeHTML.encodeJSON(value) {
                defaults.set(data, forKey: key)
            }
        }
    }
}
