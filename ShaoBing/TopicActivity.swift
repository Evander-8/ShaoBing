import Foundation
import libxml2

struct TopicActivity: Equatable {
    enum Kind: String {
        case packet = "red-packet-card"
        case lottery = "community-lottery-card"
        case basin = "jubaopen-card"
        case resource = "resource_vote-card"
        case poll = "poll-card"
    }

    struct Row: Equatable {
        let label: String
        let value: String
        var note = ""
        var percentage: Double?

        static func pollOption(_ node: xmlNodePtr, text: (String, xmlNodePtr?) -> String) -> Row {
            let percent = Double(text(".//*[@role='progressbar']/@aria-valuenow", node))
            return Row(label: text("normalize-space(.//*[contains(@class,'poll-option-text')])", node),
                       value: text("normalize-space(.//*[contains(@class,'poll-result-count')])", node),
                       percentage: percent.flatMap { (0...100).contains($0) ? $0 : nil })
        }
    }

    let kind: Kind
    let title: String
    let status: String
    var summary = ""
    var rows: [Row] = []
    var notes: [String] = []
    var records: [Row] = []
    var ballot: TopicBallot?
    var resultsAvailable = false
    var verificationRequired = false

    static func parse(in context: xmlXPathContextPtr, post: xmlNodePtr, topicID: Int,
                      text: (String, xmlNodePtr?) -> String) -> [TopicActivity] {
        let sections = NativeHTML.nodes(".//div[contains(concat(' ',normalize-space(@class),' '),' post-footer-content ')]/section[@class]", in: context, on: post)
        guard !sections.isEmpty else { return [] }
        let requiresVerification = !text("//form[@action='/reply_edit']//input[@name='human_verification_pow_challenge']/@name", nil).isEmpty
        return sections.compactMap { section -> TopicActivity? in
            let classes = NativeHTML.attr(section, "class").split(separator: " ")
            guard let kind = classes.compactMap({ Kind(rawValue: String($0)) }).first else { return nil }
            func nodes(_ path: String) -> [xmlNodePtr] { NativeHTML.nodes(path, in: context, on: section) }
            func value(_ path: String, _ node: xmlNodePtr? = nil) -> String { text("normalize-space(\(path))", node ?? section) }
            func lines(_ path: String) -> [String] { nodes(path).map { value(".", $0) }.filter { !$0.isEmpty } }
            var card: TopicActivity
            switch kind {
            case .packet:
                card = TopicActivity(kind: kind, title: value("./header/div/strong"), status: value("./header/div/span"), summary: value("./header/b"))
                card.rows = nodes("./div[contains(@class,'red-packet-card-grid')]/div").map {
                    Row(label: value("./span", $0), value: value("./strong", $0), note: value("./small", $0))
                }
                card.notes = lines("./p | ./small")
                card.verificationRequired = requiresVerification && classes.contains("is-open")
            case .lottery:
                card = TopicActivity(kind: kind, title: value("./header/div/b"), status: value("./header/div/strong"), summary: value("./header/div/em"))
                card.rows = nodes("./ul[contains(@class,'community-lottery-prizes')]/li").map {
                    Row(label: value("./strong", $0), value: value("./span", $0))
                }
                card.notes = lines("./header/div/span | ./div[contains(@class,'community-lottery-condition') or contains(@class,'community-lottery-result')] | ./p")
                card.records = nodes(".//*[contains(@class,'community-lottery-winners')]/ul/li").map {
                    Row(label: value("./a", $0), value: value("./span", $0))
                }
                card.verificationRequired = requiresVerification && classes.contains("is-open")
            case .basin:
                card = TopicActivity(kind: kind, title: "聚宝盆", status: value("./div[contains(@class,'jubaopen-head')]/span"))
                card.rows = nodes("./div[contains(@class,'jubaopen-stats')]/div").map {
                    Row(label: value("./small", $0), value: value("./b", $0))
                }
                card.notes = lines("./p | ./small")
            case .resource:
                card = TopicActivity(kind: kind, title: value("./div[contains(@class,'resource_vote-head')]/strong"),
                                     status: value("./div[contains(@class,'resource_vote-head')]/span"),
                                     summary: value("./div[contains(@class,'resource_vote-labels')]/strong"))
                card.rows = nodes("./div[contains(@class,'resource_vote-labels')]/span").map {
                    Row(label: value("./span", $0), value: value("./strong", $0))
                }
                card.notes = lines(".//*[contains(@class,'resource_vote-status')] | ./p")
                card.records = nodes(".//li[contains(@class,'resource_vote-recent-item')]").map {
                    Row(label: value("./span", $0), value: value("./strong", $0), note: value("./time", $0))
                }
            case .poll:
                card = TopicActivity(kind: kind, title: value("./div[contains(@class,'poll-head')]//strong"),
                                     status: value(".//*[contains(@class,'poll-status-badge')]"),
                                     summary: lines(".//*[contains(@class,'poll-foot-main')]/span").joined(separator: " · "))
                card.notes = lines(".//*[contains(concat(' ',normalize-space(@class),' '),' poll-status ')]")
                card.rows = nodes(".//*[contains(@class,'poll-option-row')]").map {
                    Row.pollOption($0, text: text)
                }
                card.resultsAvailable = !nodes(".//a[starts-with(@href,'/topic/\(topicID)?poll_view=results')]").isEmpty
            }
            if kind == .resource || kind == .poll {
                let closed = ["已截止", "已结束", "已关闭"].contains { card.status.contains($0) }
                let alreadyVoted = kind == .resource && card.notes.contains { note in
                    ["你已投票", "您已投票", "你已选择", "您已选择"].contains { note.contains($0) }
                }
                let exhausted = kind == .poll && card.notes.contains {
                    $0.range(of: #"剩余\s*0\s*次操作"#, options: .regularExpression) != nil
                }
                if !closed && !alreadyVoted && !exhausted {
                    card.ballot = TopicBallot.parse(kind: kind, topicID: topicID, section: section, context: context, text: text)
                }
            }
            return card.title.isEmpty ? nil : card
        }
    }
}
