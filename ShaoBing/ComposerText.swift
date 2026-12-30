import Foundation

struct EditableBody {
    let text: String
    private let suffix: String

    init(_ source: String) {
        let marker = #"(?:[\r\n]*<!--[ \t]*sb_limit_edit_time:[0-9]+:[0-9]+[ \t]*-->[ \t]*)+[\r\n]*\z"#
        if let match = source.range(of: marker, options: .regularExpression) {
            text = String(source[..<match.lowerBound])
            suffix = String(source[match])
        } else {
            text = source
            suffix = ""
        }
    }

    func restoringMarker(in edited: String) -> String {
        guard !suffix.isEmpty else { return edited }
        return EditableBody(edited).text + suffix
    }
}

struct ComposerInsertion {
    let replacement: String
    let selection: NSRange

    init(prefix: String, selected: String, placeholder: String, suffix: String) {
        let content = selected.isEmpty ? placeholder : selected
        replacement = prefix + content + suffix
        selection = NSRange(location: prefix.utf16.count, length: content.utf16.count)
    }
}

enum ComposerFormat: String, CaseIterable {
    case bold = "加粗", italic = "斜体", strike = "删除线", heading = "标题", quote = "引用"
    case code = "行内代码", block = "代码块", bullet = "无序列表", number = "有序列表"
    case link = "链接", image = "图片链接", formula = "公式", table = "表格", divider = "分割线"

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .heading: "textformat.size"
        case .quote: "text.quote"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .block: "doc.text.fill"
        case .bullet: "list.bullet"
        case .number: "list.number"
        case .link: "link"
        case .image: "photo"
        case .formula: "sum"
        case .table: "tablecells"
        case .divider: "minus"
        }
    }

    func insertion(for selected: String, atLineStart: Bool) -> ComposerInsertion {
        let line = atLineStart ? "" : "\n"
        func wrap(_ before: String, _ placeholder: String, _ after: String) -> ComposerInsertion {
            ComposerInsertion(prefix: before, selected: selected, placeholder: placeholder, suffix: after)
        }
        switch self {
        case .bold: return wrap("**", "文字", "**")
        case .italic: return wrap("*", "文字", "*")
        case .strike: return wrap("~~", "文字", "~~")
        case .heading: return wrap(line + "## ", "标题", "\n")
        case .quote, .bullet, .number:
            func prefix(_ index: Int) -> String {
                self == .quote ? "> " : self == .bullet ? "- " : "\(index + 1). "
            }
            let lines = selected.components(separatedBy: "\n").enumerated().map { index, text in
                index == 0 ? text : prefix(index) + text
            }
            return ComposerInsertion(prefix: line + prefix(0), selected: lines.joined(separator: "\n"), placeholder: self == .quote ? "引用内容" : "列表项", suffix: "\n")
        case .code, .block:
            let longest = selected.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(self == .block ? 3 : 1, longest + 1))
            if self == .block { return wrap(line + fence + "\n", "代码", "\n" + fence + "\n") }
            let pad = selected.hasPrefix("`") || selected.hasSuffix("`") ? " " : ""
            return wrap(fence + pad, "代码", pad + fence)
        case .link: return wrap("[", "链接文字", "](https://)")
        case .image: return wrap("![", "图片说明", "](https://)")
        case .formula: return wrap("$$", "公式", "$$")
        case .table: return wrap(line + "| 列1 | 列2 |\n| --- | --- |\n| ", "内容", " | 内容 |\n")
        case .divider: return wrap(line + "---\n", "", "")
        }
    }
}
