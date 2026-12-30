import Foundation
import CryptoKit

enum MediaKind: String, CaseIterable {
    case avatar, sticker, post

    static func postImage(_ url: URL) -> MediaKind {
        url.path.lowercased().contains("/sticker_pack/") ? .sticker : .post
    }

    var diskLimit: Int {
        switch self {
        case .avatar: 8 * 1024 * 1024
        case .sticker: 12 * 1024 * 1024
        case .post: 64 * 1024 * 1024
        }
    }

    var downloadLimit: Int {
        self == .avatar ? 2 * 1024 * 1024 : 15 * 1024 * 1024
    }
}

actor MediaDiskCache {
    static let shared = MediaDiskCache(root: URL.cachesDirectory.appendingPathComponent("ShaoBingMediaCache", isDirectory: true))
    private struct Entry {
        let size: Int
        var date: Date
    }
    private let root: URL
    private let limits: [MediaKind: Int]
    private let fm = FileManager.default
    private var totals: [MediaKind: Int] = [:]
    private var entries: [MediaKind: [URL: Entry]] = [:]

    init(root: URL, limits: [MediaKind: Int] = [:]) {
        self.root = root
        self.limits = limits
    }

    private func folder(_ kind: MediaKind) -> URL {
        root.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    private func fileURL(_ url: URL, kind: MediaKind) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return folder(kind).appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    private func indexIfNeeded(_ kind: MediaKind, refresh: Bool = false) {
        guard refresh || entries[kind] == nil else { return }
        if entries.isEmpty {
            // The previous flat cache used irreversible URL hashes without a media category.
            let oldFiles = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for file in oldFiles where file.lastPathComponent.count == 64 && file.lastPathComponent.allSatisfy(\.isHexDigit) {
                try? fm.removeItem(at: file)
            }
        }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = (try? fm.contentsOfDirectory(at: folder(kind), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        var index: [URL: Entry] = [:]
        var total = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            let accessed = entries[kind]?[file]?.date ?? .distantPast
            index[file] = Entry(size: size, date: max(accessed, values.contentModificationDate ?? .distantPast))
            total += size
        }
        entries[kind] = index
        totals[kind] = total
        prune(kind)
    }

    func read(_ url: URL, kind: MediaKind = .avatar) -> Data? {
        guard !Task.isCancelled else { return nil }
        indexIfNeeded(kind)
        let file = fileURL(url, kind: kind)
        guard let entry = entries[kind]?[file], entry.size <= kind.downloadLimit else { return nil }
        guard let data = try? Data(contentsOf: file) else {
            if !fm.fileExists(atPath: file.path) { forget(file, kind: kind) }
            return nil
        }
        entries[kind]?[file]?.date = Date()
        return data
    }

    func write(_ data: Data, for url: URL, kind: MediaKind = .avatar) {
        let limit = min(kind.downloadLimit, limits[kind] ?? kind.diskLimit)
        guard !Task.isCancelled, !data.isEmpty, data.count <= limit else { return }
        indexIfNeeded(kind)
        let file = fileURL(url, kind: kind)
        do {
            try fm.createDirectory(at: folder(kind), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch { return }
        forget(file, kind: kind)
        entries[kind]?[file] = Entry(size: data.count, date: Date())
        totals[kind, default: 0] += data.count
        prune(kind)
    }

    private func forget(_ file: URL, kind: MediaKind) {
        if let entry = entries[kind]?.removeValue(forKey: file) {
            totals[kind, default: 0] -= entry.size
        }
    }

    private func prune(_ kind: MediaKind) {
        let limit = limits[kind] ?? kind.diskLimit
        guard totals[kind, default: 0] > limit,
              let oldestFirst = entries[kind]?.sorted(by: { $0.value.date < $1.value.date }) else { return }
        let target = max(limit - limit / 10, oldestFirst.last?.value.size ?? 0)
        for (file, _) in oldestFirst {
            do { try fm.removeItem(at: file) }
            catch { if fm.fileExists(atPath: file.path) { continue } }
            forget(file, kind: kind)
            if totals[kind, default: 0] <= min(limit, target) { break }
        }
    }

    func usage() -> [MediaKind: Int] {
        for kind in MediaKind.allCases { indexIfNeeded(kind, refresh: true) }
        return totals
    }

    @discardableResult func clear(_ kind: MediaKind) -> Bool {
        let directory = folder(kind)
        if fm.fileExists(atPath: directory.path) {
            do { try fm.removeItem(at: directory) }
            catch {
                entries[kind] = nil
                return false
            }
        }
        entries[kind] = nil
        totals[kind] = nil
        return true
    }

    func clear() {
        for kind in MediaKind.allCases { clear(kind) }
    }
}
