import Foundation
import libxml2

struct ReplyForm {
    struct Charge: Equatable {
        let points: Int
        let remaining: Int
        let opensAt: Date
        fileprivate let key: String
    }

    let topicID: Int
    let csrf: String
    let privacy: String
    let notice: String
    let charge: Charge?
    let requiresHumanVerification: Bool
    let supportsInlineVerification: Bool

    static func parse(_ data: Data, topicID: Int, now: Date = Date()) -> ReplyForm? {
        var result: ReplyForm?
        NativeHTML.withXML(data) { context, text in
            let forms = NativeHTML.nodes("//form[@action='/reply_edit' and .//input[@name='topic_id' and @value='\(topicID)'] and .//textarea[@name='body' and not(@disabled)]]", in: context)
            guard forms.count == 1, let form = forms.first else { return }
            let checks = ".//input[@name='human_verification_pow_challenge'] | .//*[contains(@class,'cf-turnstile')]"
            let requiresVerification = !NativeHTML.nodes(checks, in: context, on: form).isEmpty
            guard requiresVerification || NativeHTML.nodes(".//*[@type='submit' and @disabled]", in: context, on: form).isEmpty else { return }
            func hidden(_ name: String) -> String {
                text(".//input[@type='hidden' and @name='\(name)' and not(@disabled)]/@value", form)
            }
            let csrf = hidden("_csrf")
            guard !csrf.isEmpty else { return }
            let privacy = text("normalize-space(.//*[contains(@class,'private-replies-notice')])", form)
            let markers = NativeHTML.nodes(".//*[@data-jubaopen-reply]", in: context, on: form)
            let key = hidden("jubaopen_request_key")
            var notice = ""
            var charge: Charge?
            if let marker = markers.first {
                let paid = NativeHTML.attr(marker, "data-paid")
                guard markers.count == 1, paid == "0" || paid == "1",
                      let timestamp = Int(NativeHTML.attr(marker, "data-opens-at")), timestamp > 0 else { return }
                let opensAt = Date(timeIntervalSince1970: TimeInterval(timestamp))
                let message = text("normalize-space(.//p)", marker)
                if paid == "1", now < opensAt {
                    guard NativeHTML.attr(marker, "data-reply-url") == ReplyRequest.paidPath, !key.isEmpty,
                          let count = Int(NativeHTML.attr(marker, "data-count")), count >= 0,
                          let match = message.firstMatch(of: #/本次回复投入\s*([0-9]+)\s*积分.*?你已参与\s*([0-9]+)\s*\/\s*([0-9]+)\s*次/#),
                          let points = Int(match.1), points > 0, Int(match.2) == count,
                          let limit = Int(match.3), limit > count else { return }
                    charge = Charge(points: points, remaining: limit - count, opensAt: opensAt, key: key)
                    notice = message
                } else if paid == "0" {
                    notice = message
                }
            } else if !NativeHTML.nodes(".//input[@name='jubaopen_request_key'] | .//*[contains(@class,'jubaopen-reply-notice')]", in: context, on: form).isEmpty {
                return
            }
            let inline = requiresVerification && markers.isEmpty &&
                !NativeHTML.nodes(".//input[@name='human_verification_pow_challenge']", in: context, on: form).isEmpty
            result = ReplyForm(topicID: topicID, csrf: csrf, privacy: privacy, notice: notice, charge: charge,
                               requiresHumanVerification: requiresVerification, supportsInlineVerification: inline)
        }
        return result
    }

    func request(body: String, confirmed: Charge?, now: Date = Date()) -> ReplyRequest? {
        guard !requiresHumanVerification, confirmed == charge,
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var fields = [("_csrf", csrf), ("topic_id", String(topicID)), ("body", body)]
        if let charge {
            guard now < charge.opensAt else { return nil }
            fields += [("jubaopen_request_key", charge.key), ("jubaopen_confirm", "1")]
            let encoded = NativeFormEncoding.multipart(fields.map { FormField(name: $0.0, value: $0.1) })
            return ReplyRequest(topicID: topicID, ajax: true, contentType: encoded.contentType, body: encoded.body)
        }
        let encoded = NativeFormEncoding.formURLEncoded(fields)
        return ReplyRequest(topicID: topicID, ajax: false, contentType: encoded.contentType, body: encoded.body)
    }
}

struct ReplyRequest {
    typealias Outcome = (posted: Bool, message: String, needsVerification: Bool)
    static let paidPath = "/jubaopen_reply"
    static let uncertain: Outcome = (false, "暂时无法确认聚宝盆回复结果，请返回话题核对参与次数和积分记录，避免重复扣费。", true)

    let topicID: Int
    let ajax: Bool
    var path: String { ajax ? Self.paidPath : "/reply_edit" }
    let contentType: String
    let body: Data

    func send(post: (URL, String, Data, URL?, Bool) async throws -> (Data, URL, Int) = Community.post) async -> Outcome {
        do {
            let (data, location, status) = try await post(Community.url(path), contentType, body, Community.url("/topic/\(topicID)"), ajax)
            if ajax && location.path != path { return Self.uncertain }
            return AccountSettingsService.replyResult(data, location: location, status: status, topicID: topicID)
        } catch {
            return ajax ? Self.uncertain : (false, Community.friendlyError(error), false)
        }
    }
}
