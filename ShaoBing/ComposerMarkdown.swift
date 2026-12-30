import Foundation

struct ComposerMarkdown {
    struct Photo: Identifiable {
        let url: URL
        let alt: String
        let range: NSRange
        var id: Int { range.location }
    }

    enum Inline {
        case text(String)
        case code(String)
        case sticker(String)
        case image(Photo)
    }

    struct Block {
        enum Kind: Equatable {
            case paragraph, heading(Int), quote, list(String), code, table, divider
        }
        let kind: Kind
        let cells: [[Inline]]
        var columns = 1
    }

    private let source: NSString
    private(set) var blocks: [Block] = []
    private(set) var images: [Photo] = []
    private(set) var stickerIDs: [String] = []

    private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(?:> ?)?(`{3,}(?=[^`]*$)|~{3,})(.*)$"#)
    private static let prefix = try! NSRegularExpression(pattern: #"^ {0,3}(?:(#{1,6})(?:[ \t]+|$)|(>)[ \t]?|([-*+]|\d{1,9}[.)])[ \t]+)"#)
    private static let divider = try! NSRegularExpression(pattern: #"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
    private static let separator = try! NSRegularExpression(pattern: #"^[ \t]*:?-{3,}:?[ \t]*$"#)
    private static let token = try! NSRegularExpression(pattern: #"""
    \\.|(?<!`)(`+)(?!`)([\s\S]*?)(?<!`)\1(?!`)|\[表情:(\d+)\]|!\[((?:\\.|[^\]\\\r\n])*)\]\([ \t]*(<[^<>\r\n]+>|(?:[^()\s\\]|\\.|\([^()\s]*\))+)(?:[ \t]+(?:"[^"]*"|'[^']*'))?[ \t]*\)|(\|)
    """#)

    init(_ text: String) {
        source = text as NSString
        var lines: [NSRange] = []
        var offset = 0
        while offset < source.length {
            var end = 0
            var contentEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
            lines.append(NSRange(location: offset, length: contentEnd - offset))
            offset = end
        }
        var index = 0
        var paragraph: NSRange?
        func match(_ regex: NSRegularExpression, _ range: NSRange) -> NSTextCheckingResult? {
            regex.firstMatch(in: text, range: range)
        }
        while index < lines.count {
            let line = lines[index]
            let blank = source.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty
            if paragraph == nil, !blank {
                var indented: [String] = []
                while index < lines.count {
                    let raw = source.substring(with: lines[index])
                    guard raw.hasPrefix("    ") || raw.hasPrefix("\t") else { break }
                    indented.append(String(raw.dropFirst(raw.hasPrefix("\t") ? 1 : 4)))
                    index += 1
                }
                if !indented.isEmpty {
                    blocks.append(Block(kind: .code, cells: [[.code(indented.joined(separator: "\n"))]]))
                    continue
                }
            }
            let opening = match(Self.fence, line)
            let prefix = match(Self.prefix, line)
            let divider = match(Self.divider, line) != nil
            let columns = index + 1 < lines.count ? tableColumns(header: line, separator: lines[index + 1]) : 0
            if !blank && opening == nil && prefix == nil && !divider && columns == 0 {
                paragraph = paragraph.map { NSUnionRange($0, line) } ?? line
                index += 1
                continue
            }
            if let range = paragraph {
                blocks.append(Block(kind: .paragraph, cells: [inline(range)]))
                paragraph = nil
            }
            index += 1
            if blank { continue }
            if let opening {
                let marker = source.substring(with: opening.range(at: 1))
                var body: [String] = []
                while index < lines.count {
                    let inner = lines[index]
                    index += 1
                    if let close = match(Self.fence, inner), source.substring(with: close.range(at: 1)).hasPrefix(marker),
                       source.substring(with: close.range(at: 2)).trimmingCharacters(in: .whitespaces).isEmpty { break }
                    body.append(source.substring(with: inner))
                }
                blocks.append(Block(kind: .code, cells: [[.code(body.joined(separator: "\n"))]]))
            } else if columns > 0 {
                var ranges = tableCells(line)
                index += 1
                while index < lines.count {
                    let row = tableCells(lines[index])
                    guard row.count == columns else { break }
                    ranges += row
                    index += 1
                }
                let cells = ranges.map { inline($0) }
                blocks.append(Block(kind: .table, cells: cells, columns: columns))
            } else if divider {
                blocks.append(Block(kind: .divider, cells: []))
            } else if let prefix {
                let kind: Block.Kind
                if prefix.range(at: 1).length > 0 { kind = .heading(prefix.range(at: 1).length) }
                else if prefix.range(at: 2).length > 0 { kind = .quote }
                else {
                    let marker = source.substring(with: prefix.range(at: 3))
                    kind = .list(marker.count == 1 ? "•" : marker)
                }
                let rest = NSRange(location: NSMaxRange(prefix.range), length: line.length - prefix.range.length)
                blocks.append(Block(kind: kind, cells: [inline(rest)]))
            }
        }
        if let range = paragraph { blocks.append(Block(kind: .paragraph, cells: [inline(range)])) }
    }

    private func tableColumns(header: NSRange, separator: NSRange) -> Int {
        guard source.range(of: "|", range: separator).location != NSNotFound,
              source.range(of: "---", range: separator).location != NSNotFound else { return 0 }
        let parts = tableCells(separator)
        guard !parts.isEmpty, parts.allSatisfy({ Self.separator.firstMatch(in: source as String, range: $0) != nil }),
              parts.count == tableCells(header).count else { return 0 }
        return parts.count
    }

    private func tableCells(_ line: NSRange) -> [NSRange] {
        let separators = Self.token.matches(in: source as String, range: line).filter { $0.range(at: 6).length > 0 }
        guard !separators.isEmpty else { return [] }
        var cells: [NSRange] = []
        var start = line.location
        for mark in separators {
            let part = NSRange(location: start, length: mark.range.location - start)
            if start != line.location || !source.substring(with: part).trimmingCharacters(in: .whitespaces).isEmpty { cells.append(part) }
            start = NSMaxRange(mark.range)
        }
        let end = NSRange(location: start, length: NSMaxRange(line) - start)
        if !source.substring(with: end).trimmingCharacters(in: .whitespaces).isEmpty { cells.append(end) }
        return cells
    }

    private mutating func inline(_ range: NSRange) -> [Inline] {
        var result: [Inline] = []
        var start = range.location
        for match in Self.token.matches(in: source as String, range: range) {
            let part: Inline
            if match.range(at: 1).length > 0 {
                var body = source.substring(with: match.range(at: 2)).replacingOccurrences(of: "\n", with: " ")
                if body.hasPrefix(" "), body.hasSuffix(" "), !body.allSatisfy({ $0 == " " }) { body = String(body.dropFirst().dropLast()) }
                part = .code(body)
            } else if match.range(at: 3).length > 0 {
                let id = source.substring(with: match.range(at: 3))
                stickerIDs.append(id)
                part = .sticker(id)
            } else if match.range(at: 5).length > 0 {
                let raw = source.substring(with: match.range(at: 5)).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
                guard let url = URL(string: raw, relativeTo: Community.home)?.absoluteURL,
                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { continue }
                let image = Photo(url: url, alt: source.substring(with: match.range(at: 4)), range: match.range)
                images.append(image)
                part = .image(image)
            } else { continue }
            if match.range.location > start {
                result.append(.text(source.substring(with: NSRange(location: start, length: match.range.location - start))))
            }
            result.append(part)
            start = NSMaxRange(match.range)
        }
        if start < NSMaxRange(range) {
            result.append(.text(source.substring(with: NSRange(location: start, length: NSMaxRange(range) - start))))
        }
        return result
    }

    func moveImage(from: Int, to: Int) -> (range: NSRange, replacement: String)? {
        guard images.indices.contains(from), images.indices.contains(to), from != to else { return nil }
        let lower = min(from, to)
        let positions = images[lower...max(from, to)].map(\.range)
        var tokens = positions.map { source.substring(with: $0) }
        let moving = tokens.remove(at: from - lower)
        tokens.insert(moving, at: to - lower)
        let span = NSUnionRange(images[from].range, images[to].range)
        let result = NSMutableString(string: source.substring(with: span))
        for (range, token) in zip(positions, tokens).reversed() {
            result.replaceCharacters(in: NSRange(location: range.location - span.location, length: range.length), with: token)
        }
        return (span, result as String)
    }
}
