import Foundation

enum ReadingReference {
    static func floor(parent: Int?, label: String) -> Int? {
        if let parent, parent >= 0 { return parent }
        guard !label.isEmpty, let range = label.range(of: #"(?:#\s*\d+|第?\s*\d+\s*楼)"#, options: .regularExpression) else { return nil }
        return Int(label[range].filter(\.isNumber))
    }

    static func link(topic: Int, page: Int, reply: TopicReply) -> URL {
        Community.url("/topic/\(topic)?p=\(page)&floor=\(reply.floor)#replyid\(reply.id)")
    }
}

enum ReadingFilter: Equatable {
    case all, op, author(String)

    var label: String {
        switch self {
        case .all: "全部回复"
        case .op: "只看楼主"
        case .author(let name): "只看 \(name)"
        }
    }

    func includes(_ reply: TopicReply) -> Bool {
        switch self {
        case .all: true
        case .op: reply.isOP
        case .author(let name): reply.author == name
        }
    }
}

struct ReadingRow: Identifiable {
    let reply: TopicReply
    let reference: Int?
    let isChild: Bool
    let childCount: Int
    let isExpanded: Bool
    var floor: Int { reply.floor }
    var id: String { "floor-\(floor)" }
}

struct ReadingIndex {
    private var byFloor: [Int: TopicReply] = [:]
    private var references: [Int: Int] = [:]
    private var roots: [Int: Int] = [:]
    private var children: [Int: [TopicReply]] = [:]
    private let ordered: [TopicReply]
    private var expanded: Set<Int> = []
    private(set) var collapsed: Set<Int> = []
    private(set) var rows: [ReadingRow] = []
    private(set) var selection: ReadingFilter = .all
    private(set) var reversed = false

    init(_ replies: [TopicReply] = [], preserving previous: ReadingIndex? = nil, samePage: Bool = false) {
        var seen = Set<Int>()
        ordered = replies.filter { seen.insert($0.floor).inserted }.sorted { $0.floor < $1.floor }
        byFloor = Dictionary(uniqueKeysWithValues: ordered.map { ($0.floor, $0) })
        for reply in ordered where roots[reply.floor] == nil {
            var path: [Int] = []
            var visited = Set<Int>()
            var current = reply.floor
            while roots[current] == nil, visited.insert(current).inserted {
                path.append(current)
                guard let target = byFloor[current] else { break }
                let reference = ReadingReference.floor(parent: target.parentFloor, label: target.replyRef)
                references[current] = reference
                guard let parent = reference, byFloor[parent] != nil else { break }
                current = parent
            }
            let root = roots[current] ?? current
            for floor in path { roots[floor] = root }
        }
        for reply in ordered {
            if let root = roots[reply.floor], root != reply.floor {
                children[root, default: []].append(reply)
            }
        }
        if let previous {
            selection = previous.selection
            reversed = previous.reversed
            if samePage {
                expanded = previous.expanded.intersection(children.keys)
                collapsed = previous.collapsed.intersection(seen)
            }
        }
        rebuild()
    }

    mutating func filter(_ value: ReadingFilter) {
        selection = value
        rebuild()
    }

    mutating func toggleOrder() {
        reversed.toggle()
        rebuild()
    }

    mutating func toggleThread(_ floor: Int) {
        if !expanded.insert(floor).inserted { expanded.remove(floor) }
        if expanded.contains(floor) {
            for child in children[floor] ?? [] { collapsed.remove(child.floor) }
        }
        rebuild()
    }

    mutating func toggleBody(_ floor: Int) {
        if !collapsed.insert(floor).inserted { collapsed.remove(floor) }
    }

    mutating func showAll(expanded show: Bool) {
        expanded = show ? Set(children.keys) : []
        collapsed = show ? [] : Set(ordered.filter(selection.includes).map(\.floor))
        rebuild()
    }

    mutating func reveal(_ floor: Int) {
        guard let reply = byFloor[floor] else { return }
        if !selection.includes(reply) { selection = .all }
        collapsed.remove(floor)
        if let root = roots[floor], root != floor {
            expanded.insert(root)
            collapsed.remove(root)
        }
        rebuild()
    }

    private mutating func rebuild() {
        var result: [ReadingRow] = []
        for reply in reversed ? Array(ordered.reversed()) : ordered {
            guard selection.includes(reply) else { continue }
            if selection == .all, roots[reply.floor] != reply.floor { continue }
            let replies = selection == .all ? children[reply.floor] ?? [] : []
            let open = expanded.contains(reply.floor)
            result.append(ReadingRow(reply: reply, reference: references[reply.floor], isChild: false,
                                     childCount: replies.count, isExpanded: open))
            if open {
                for child in replies {
                    result.append(ReadingRow(reply: child, reference: references[child.floor], isChild: true,
                                             childCount: 0, isExpanded: false))
                }
            }
        }
        rows = result
    }
}

struct ReadingMatch: Identifiable {
    let page: Int
    let floor: Int
    let block: Int?
    let author: String
    let excerpt: String
    var id: String { "\(page)-\(floor)" }

    static func find(_ query: String, in detail: TopicDetail, includeBody: Bool = true) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var matches: [Self] = []
        func append(_ floor: Int, _ author: String, _ blocks: [ContentBlock], title: String = "") {
            func match(_ text: String, _ block: Int?) -> Bool {
                guard let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { return false }
                let start = text.index(range.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
                let excerpt = String(text[start...].prefix(100)).replacingOccurrences(of: "\n", with: " ")
                matches.append(Self(page: detail.currentPage, floor: floor, block: block, author: author, excerpt: excerpt))
                return true
            }
            if match(title, nil) { return }
            for (i, block) in blocks.enumerated() {
                let text: String
                switch block {
                case .heading(_, let value), .code(let value), .image(_, let value): text = value
                case .paragraph(let value), .quote(let value): text = String(value.characters)
                }
                if match(text, i) { return }
            }
            _ = match(author, nil)
        }
        if includeBody { append(0, detail.author, detail.blocks, title: detail.title) }
        var seen = Set<Int>()
        for reply in detail.replies where seen.insert(reply.floor).inserted {
            append(reply.floor, reply.author, reply.blocks)
        }
        return matches
    }
}
