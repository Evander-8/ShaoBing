import Foundation
import libxml2

struct TopicBallot: Equatable {
    struct Option: Identifiable, Equatable {
        let id: String
        let label: String
    }

    let topicID: Int
    let pollID: Int?
    let options: [Option]
    let multiple: Bool
    let requiresReason: Bool
    private let csrf: String
    private let initial: String
    var selected: Set<String> { Set(initial.split(separator: ",").map(String.init)) }
    var isResource: Bool { pollID == nil }

    static func parse(kind: TopicActivity.Kind, topicID: Int, section: xmlNodePtr, context: xmlXPathContextPtr,
                      text: (String, xmlNodePtr?) -> String) -> TopicBallot? {
        let resource = kind == .resource
        let action = resource ? "/resource_vote_submit" : "/poll_vote"
        let name = resource ? "choice" : "option_ids[]"
        let forms = NativeHTML.nodes(".//form[@action='\(action)' and @method='post']", in: context, on: section)
        guard topicID > 0, forms.count == 1, let form = forms.first else { return nil }
        func nodes(_ path: String) -> [xmlNodePtr] { NativeHTML.nodes(path, in: context, on: form) }
        func field(_ name: String) -> String {
            text(".//input[@type='hidden' and @name='\(name)' and not(@disabled)]/@value", form)
        }
        let csrf = field("_csrf")
        let button = resource ? ".//button[@type='submit' and not(@disabled)]" : ".//button[@name='poll_action' and @value='save' and not(@disabled)]"
        guard !csrf.isEmpty, !nodes(button).isEmpty, nodes(".//fieldset[@disabled] | .//input[@name='\(name)' and @disabled]").isEmpty else { return nil }
        let pollID = Int(field("poll_id"))
        if resource {
            guard field("topic_id") == String(topicID), nodes(".//input[@name='choice' and @checked]").isEmpty else { return nil }
        } else {
            guard (pollID ?? 0) > 0 else { return nil }
        }
        let inputs = nodes(".//label/input[@name='\(name)' and (@type='radio' or @type='checkbox')]")
        let options = inputs.map { input in
            Option(id: NativeHTML.attr(input, "value"), label: text(resource ? "normalize-space(../span)" : "normalize-space(../span[contains(@class,'poll-option-text')])", input))
        }
        let ids = Set(options.map(\.id))
        guard options.count >= 2, ids.count == options.count, options.allSatisfy({ !$0.label.isEmpty }) else { return nil }
        if resource {
            guard ids == ["0", "1"] else { return nil }
        } else if !ids.allSatisfy({ (Int($0) ?? 0) > 0 }) { return nil }
        return TopicBallot(topicID: topicID, pollID: resource ? nil : pollID, options: options,
                           multiple: !resource && inputs.allSatisfy { NativeHTML.attr($0, "type") == "checkbox" },
                           requiresReason: !resource && !nodes(".//*[@name='poll_reason']").isEmpty,
                           csrf: csrf, initial: resource ? "" : field("poll_initial"))
    }

    func fields(selection: Set<String>, reason: String) -> [(String, String)]? {
        guard !selection.isEmpty, selection != selected, multiple || selection.count == 1,
              selection.isSubset(of: Set(options.map(\.id))) else { return nil }
        var values = [("_csrf", csrf)]
        if let pollID {
            values += [("poll_id", String(pollID)), ("poll_initial", initial), ("poll_action", "save")]
            for option in options where selection.contains(option.id) { values.append(("option_ids[]", option.id)) }
            if requiresReason {
                let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.replacingOccurrences(of: #"[\p{Z}\p{C}]"#, with: "", options: .regularExpression).unicodeScalars.count >= 5 else { return nil }
                values.append(("poll_reason", trimmed))
            }
        } else if let choice = selection.first {
            values += [("topic_id", String(topicID)), ("choice", choice)]
        }
        return values
    }

    func submit(selection: Set<String>, reason: String) async throws -> String {
        guard let values = fields(selection: selection, reason: reason) else { return "请检查投票选项和理由。" }
        let encoded = NativeFormEncoding.formURLEncoded(values)
        let path = isResource ? "/resource_vote_submit" : "/poll_vote"
        let (data, location, status) = try await Community.post(Community.url(path), contentType: encoded.contentType,
                                                                body: encoded.body, referer: Community.url("/topic/\(topicID)"))
        if location.path == "/login" { return "请登录后再投票。" }
        guard location.path == path || location.path == "/topic/\(topicID)" else { return "请核对投票记录，避免重复投票。" }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], NativeHTML.parseOKFlag(json["ok"]) != nil {
            return NativeHTML.submitResult(data, status: status, defaultSuccess: "投票已提交").1
        }
        let feedback = NativeHTML.feedbackMessage(in: data)
        if feedback.isError { return feedback.message }
        if (200..<300).contains(status), !feedback.message.isEmpty { return feedback.message }
        return "请核对最新投票状态，避免重复提交。"
    }
}

extension TopicBallot {
    static func results(topicID: Int, resource: Bool, next: URL?) async throws -> (rows: [TopicActivity.Row], next: URL?) {
        let path = resource ? "/resource_vote_records" : "/topic/\(topicID)"
        func matches(_ url: URL) -> Bool {
            guard Community.isInternal(url), url.path == path,
                  let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
            return resource ? query.contains(URLQueryItem(name: "topic_id", value: String(topicID)))
                : query.contains(URLQueryItem(name: "poll_view", value: "results"))
        }
        let url = next ?? Community.url(path + (resource ? "?topic_id=\(topicID)" : "?poll_view=results"))
        guard matches(url) else { throw URLError(.badURL) }
        let (data, location) = try await Community.loadHTML(url)
        guard matches(location) else { throw URLError(.badServerResponse) }
        var rows: [TopicActivity.Row] = []
        var more: URL?
        var found = false
        NativeHTML.withXML(data) { context, text in
            let root = resource ? "//section[contains(concat(' ',normalize-space(@class),' '),' resource_vote-records ')]" : "//div[contains(@class,'post-footer-content')]/section[contains(@class,'poll-card')]"
            guard let section = NativeHTML.nodes(root, in: context).first else { return }
            found = true
            if resource {
                for item in NativeHTML.nodes(".//ol[contains(@class,'resource_vote-records-list')]/li", in: context, on: section) {
                    rows.append(TopicActivity.Row(label: text("./span", item), value: text("./strong", item), note: text("./time", item)))
                }
                let href = text(".//nav[contains(@class,'resource_vote-records-pages')]//a[@rel='next' or contains(.,'下一页')]/@href", section)
                if !href.isEmpty, let target = URL(string: href, relativeTo: location)?.absoluteURL, matches(target), target != location { more = target }
            } else {
                for item in NativeHTML.nodes(".//*[contains(@class,'poll-option-row')]", in: context, on: section) {
                    let row = TopicActivity.Row.pollOption(item, text: text)
                    if !row.value.isEmpty { rows.append(row) }
                }
            }
        }
        guard found, resource || !rows.isEmpty else { throw URLError(.cannotParseResponse) }
        return (rows, more)
    }
}
