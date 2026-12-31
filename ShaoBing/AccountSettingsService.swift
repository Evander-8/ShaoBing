import Foundation
import libxml2

struct SignatureSettingsPage: Equatable {
    let csrf: String
    let signature: String
    let hideAllSignatures: Bool
}

struct PrivacyOptionItem: Identifiable, Equatable {
    let value: String
    let label: String
    var enabled: Bool
    var id: String { value }
}

struct PrivacySettingsPage: Equatable {
    let csrf: String
    var visibilityItems: [PrivacyOptionItem]
    let directPolicy: String
    let policyOptions: [SelectOption]
}

struct NotificationSettingsPage: Equatable {
    let csrf: String
    var items: [PrivacyOptionItem]
}

struct BlockSettingsPage: Equatable {
    let csrf: String
    let blockAI: Bool
    let quotaText: String
    let blockedUsers: [String]
}

struct IdentityRequirementRow: Identifiable, Equatable {
    let label: String
    let met: Bool
    var id: String { label }
}

struct IdentityCenterPage: Equatable {
    let csrf: String
    let benefits: [String]
    let requirements: [IdentityRequirementRow]
    let canSubmit: Bool
}

struct ProfileSettingsPage: Equatable {
    let csrf: String
    let bioCSRF: String
    let avatarCSRF: String
    let logoutCSRF: String
    let username: String
    let uid: String
    let email: String
    let registeredAt: String
    let points: String
    let bio: String
    let avatarStyle: String
    let avatarSeed: String
    let avatarStyleOptions: [SelectOption]
}

struct TopicActionTokens: Equatable {
    let favoriteCSRF: String
    let donateCSRF: String
    let donateRequestKey: String
}

enum AccountSettingsService {
    static func loadSignature() async throws -> SignatureSettingsPage {
        let (data, _) = try await Community.loadHTML(Community.url("/post_signature"))
        return parseSignature(data)
    }

    static func parseSignature(_ data: Data) -> SignatureSettingsPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/post_signature']")
        var sig = ""
        var hideAll = false
        NativeHTML.withXML(data) { context, text in
            sig = text("//form[@action='/post_signature']//textarea[@name='signature']", nil)
            if let obj = xmlXPathEvalExpression("//form[@action='/post_signature']//input[@name='hidden'][1]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    hideAll = xmlHasProp(node, "checked") != nil
                }
            }
        }
        return SignatureSettingsPage(csrf: hidden["_csrf"] ?? "", signature: sig, hideAllSignatures: hideAll)
    }

    static func saveSignature(page: SignatureSettingsPage, signature: String, hideAll: Bool) async throws -> (Bool, String) {
        var fields: [(String, String)] = [("_csrf", page.csrf), ("signature", signature)]
        if hideAll { fields.append(("hidden", "1")) }
        let enc = NativeFormEncoding.formURLEncoded(fields)
        let (data, _, status) = try await Community.post(Community.url("/post_signature"), contentType: enc.contentType, body: enc.body, referer: Community.url("/post_signature"))
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "签名设置已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func loadPrivacy() async throws -> PrivacySettingsPage {
        let (data, _) = try await Community.loadHTML(Community.url("/user_privacy"))
        return parsePrivacy(data)
    }

    static func parsePrivacy(_ data: Data) -> PrivacySettingsPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[not(@action='/logout')]")
        var items: [PrivacyOptionItem] = []
        var directPolicy = "everyone"
        let opts = NativeHTML.selectOptions(in: data, selectName: "direct_policy")
        NativeHTML.withXML(data) { context, text in
            if let obj = xmlXPathEvalExpression("//form[not(@action='/logout')]//input[@name='public[]']", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let node = set.nodeTab[i]!
                        let val = NativeHTML.attr(node, "value")
                        let checked = xmlHasProp(node, "checked") != nil
                        let label = text("normalize-space(ancestor::label[1])", node)
                        items.append(PrivacyOptionItem(value: val, label: label.isEmpty ? val : label, enabled: checked))
                    }
                }
            }
            if let sObj = xmlXPathEvalExpression("//select[@name='direct_policy']/option[@selected][1]", context) {
                defer { xmlXPathFreeObject(sObj) }
                if let set = sObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    directPolicy = NativeHTML.attr(node, "value")
                }
            }
        }
        return PrivacySettingsPage(csrf: hidden["_csrf"] ?? "", visibilityItems: items, directPolicy: directPolicy, policyOptions: opts)
    }

    static func savePrivacy(csrf: String, items: [PrivacyOptionItem], directPolicy: String) async throws -> (Bool, String) {
        var fields: [(String, String)] = [("_csrf", csrf), ("direct_policy", directPolicy)]
        for item in items where item.enabled {
            fields.append(("public[]", item.value))
        }
        let enc = NativeFormEncoding.formURLEncoded(fields)
        let (data, _, status) = try await Community.post(Community.url("/user_privacy"), contentType: enc.contentType, body: enc.body, referer: Community.url("/user_privacy"))
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "隐私设置已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func loadNotificationSettings() async throws -> NotificationSettingsPage {
        let (data, _) = try await Community.loadHTML(Community.url("/user_privacy?tab=notifications"))
        return parseNotificationSettings(data)
    }

    static func parseNotificationSettings(_ data: Data) -> NotificationSettingsPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[not(@action='/logout')]")
        var items: [PrivacyOptionItem] = []
        NativeHTML.withXML(data) { context, text in
            if let obj = xmlXPathEvalExpression("//form[not(@action='/logout')]//input[@name='notification_enabled[]']", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let node = set.nodeTab[i]!
                        let val = NativeHTML.attr(node, "value")
                        let checked = xmlHasProp(node, "checked") != nil
                        let label = text("normalize-space(ancestor::label[1])", node)
                        items.append(PrivacyOptionItem(value: val, label: label.isEmpty ? val : label, enabled: checked))
                    }
                }
            }
        }
        return NotificationSettingsPage(csrf: hidden["_csrf"] ?? "", items: items)
    }

    static func saveNotificationSettings(csrf: String, items: [PrivacyOptionItem]) async throws -> (Bool, String) {
        var fields: [(String, String)] = [("_csrf", csrf)]
        for item in items where item.enabled {
            fields.append(("notification_enabled[]", item.value))
        }
        let enc = NativeFormEncoding.formURLEncoded(fields)
        let target = Community.url("/user_privacy?tab=notifications")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "通知设置已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func loadBlockSettings() async throws -> BlockSettingsPage {
        let (data, _) = try await Community.loadHTML(Community.url("/user_block"))
        return parseBlockSettings(data)
    }

    static func parseBlockSettings(_ data: Data) -> BlockSettingsPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/user_block']")
        var blockAI = false
        var quota = ""
        var users: [String] = []
        NativeHTML.withXML(data) { context, text in
            if let obj = xmlXPathEvalExpression("//form[@action='/user_block']//input[@name='block_ai'][1]", context) {
                defer { xmlXPathFreeObject(obj) }
                if let set = obj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    blockAI = xmlHasProp(node, "checked") != nil
                }
            }
            let body = text("normalize-space(//div[contains(@class,'main-panel')])", nil)
            if let range = body.range(of: #"\d+\s*/\s*\d+"#, options: .regularExpression) {
                quota = String(body[range])
            }
            if let uObj = xmlXPathEvalExpression("//*[contains(@class,'user-block')]//li[not(contains(@class,'empty'))]", context) {
                defer { xmlXPathFreeObject(uObj) }
                if let set = uObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let t = text("normalize-space(.)", set.nodeTab[i])
                        if !t.isEmpty { users.append(t) }
                    }
                }
            }
        }
        return BlockSettingsPage(csrf: hidden["_csrf"] ?? "", blockAI: blockAI, quotaText: quota, blockedUsers: users)
    }

    static func saveBlockAI(csrf: String, blockAI: Bool) async throws -> (Bool, String) {
        var fields: [(String, String)] = [("_csrf", csrf), ("block_action", "ai_settings")]
        if blockAI { fields.append(("block_ai", "1")) }
        let enc = NativeFormEncoding.formURLEncoded(fields)
        let target = Community.url("/user_block")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "屏蔽设置已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func loadIdentityCenter() async throws -> IdentityCenterPage {
        let (data, _) = try await Community.loadHTML(Community.url("/identity_center"))
        return parseIdentityCenter(data)
    }

    static func parseIdentityCenter(_ data: Data) -> IdentityCenterPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[not(@action='/logout')]")
        var benefits: [String] = []
        var reqs: [IdentityRequirementRow] = []
        NativeHTML.withXML(data) { context, text in
            if let bObj = xmlXPathEvalExpression("//div[contains(@class,'main-panel')]//li", context) {
                defer { xmlXPathFreeObject(bObj) }
                if let set = bObj.pointee.nodesetval?.pointee {
                    for i in 0..<min(8, Int(set.nodeNr)) {
                        let t = text("normalize-space(.)", set.nodeTab[i])
                        if !t.isEmpty && t.count >= 8 { benefits.append(t) }
                    }
                }
            }
            if let rObj = xmlXPathEvalExpression("//div[contains(@class,'main-panel')]//tbody/tr", context) {
                defer { xmlXPathFreeObject(rObj) }
                if let set = rObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let tr = set.nodeTab[i]!
                        let label = text("normalize-space(./td[1])", tr)
                        let state = text("normalize-space(./td[2])", tr)
                        if !label.isEmpty {
                            reqs.append(IdentityRequirementRow(label: label, met: state.contains("✓") || state.contains("已满足")))
                        }
                    }
                }
            }
        }
        return IdentityCenterPage(csrf: hidden["_csrf"] ?? "", benefits: benefits, requirements: reqs, canSubmit: !(hidden["_csrf"] ?? "").isEmpty)
    }

    static func loadProfileSettings() async throws -> ProfileSettingsPage {
        let (data, _) = try await Community.loadHTML(Community.url("/profile"))
        return parseProfileSettings(data)
    }

    static func parseProfileSettings(_ data: Data) -> ProfileSettingsPage {
        let bioHidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[.//textarea[@name='bio']]")
        let avatarHidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[.//select[@name='avatar_style']]")
        let logoutHidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/logout']")
        let styles = NativeHTML.selectOptions(in: data, selectName: "avatar_style")
        var bio = ""
        var style = avatarHidden["avatar_style"] ?? ""
        var username = ""
        var uid = ""
        var email = ""
        var registeredAt = ""
        var points = ""
        NativeHTML.withXML(data) { context, text in
            bio = text("//textarea[@name='bio']", nil)
            if let sObj = xmlXPathEvalExpression("//select[@name='avatar_style']/option[@selected][1]", context) {
                defer { xmlXPathFreeObject(sObj) }
                if let set = sObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    style = NativeHTML.attr(node, "value")
                }
            }
            let raw = text("normalize-space(//div[contains(@class,'main-panel')])", nil)
            func extract(_ pattern: String) -> String {
                guard let r = raw.range(of: pattern, options: .regularExpression) else { return "" }
                return String(raw[r])
            }
            username = text("//aside//a[contains(@class,'user-name')]", nil)
            if let r = raw.range(of: #"用户 UID\s*(\d+)"#, options: .regularExpression) {
                uid = String(raw[r]).filter(\.isNumber)
            }
            if let r = raw.range(of: #"\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}"#, options: .regularExpression) {
                registeredAt = String(raw[r])
            }
            if let r = raw.range(of: #"积分\s*[\d,]+"#, options: .regularExpression) {
                points = String(raw[r]).replacingOccurrences(of: "积分", with: "").trimmingCharacters(in: .whitespaces)
            }
            email = extract(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        }
        return ProfileSettingsPage(
            csrf: bioHidden["_csrf"] ?? avatarHidden["_csrf"] ?? logoutHidden["_csrf"] ?? "",
            bioCSRF: bioHidden["_csrf"] ?? "",
            avatarCSRF: avatarHidden["_csrf"] ?? "",
            logoutCSRF: logoutHidden["_csrf"] ?? "",
            username: username, uid: uid, email: email,
            registeredAt: registeredAt, points: points, bio: bio,
            avatarStyle: style, avatarSeed: avatarHidden["avatar_seed"] ?? "",
            avatarStyleOptions: styles
        )
    }

    static func saveBio(csrf: String, bio: String) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf), ("profile_field", "bio"), ("bio", bio)])
        let target = Community.url("/profile")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "个人简介已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func saveAvatarStyle(csrf: String, style: String, seed: String) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf), ("profile_field", "avatar"), ("avatar_style", style), ("avatar_seed", seed)])
        let target = Community.url("/profile")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "预置头像已保存", defaultFailure: "保存失败（HTTP \(status)）")
    }

    static func logout(csrf: String) async throws -> Bool {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf)])
        let (_, _, status) = try await Community.post(Community.url("/logout"), contentType: enc.contentType, body: enc.body, referer: Community.url("/profile"))
        return status < 400
    }

    static func loadTopicActions(topicID: Int) async throws -> TopicActionTokens {
        let (tData, location) = try await Community.loadHTML(Community.url("/topic/\(topicID)"))
        guard location.path == "/topic/\(topicID)" else { throw URLError(.cannotParseResponse) }
        let favHidden = NativeHTML.hiddenFields(in: tData, formXPath: "//form[@action='/topic_favorite']")
        return TopicActionTokens(favoriteCSRF: favHidden["_csrf"] ?? "", donateCSRF: "", donateRequestKey: "")
    }

    static func donationTokens(topicID: Int) async throws -> TopicActionTokens {
        let (data, location) = try await Community.loadHTML(Community.url("/donate?topic_id=\(topicID)"))
        let fields = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/donate']")
        guard location.path == "/donate", fields["topic_id"] == String(topicID),
              let csrf = fields["_csrf"], !csrf.isEmpty, let key = fields["request_key"], !key.isEmpty else {
            throw URLError(.cannotParseResponse)
        }
        return TopicActionTokens(favoriteCSRF: "", donateCSRF: csrf, donateRequestKey: key)
    }

    static func loadReplyForm(topicID: Int) async throws -> ReplyForm? {
        let (data, location) = try await Community.loadHTML(Community.url("/topic/\(topicID)"))
        guard location.path == "/topic/\(topicID)" else { return nil }
        return ReplyForm.parse(data, topicID: topicID)
    }

    static func replyResult(_ data: Data, location: URL, status: Int, topicID: Int) -> ReplyRequest.Outcome {
        if location.path == ReplyRequest.paidPath {
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ok = NativeHTML.parseOKFlag(json["ok"]), !ok || (200..<300).contains(status) else {
                return ReplyRequest.uncertain
            }
            let result = NativeHTML.submitResult(data, status: status, defaultSuccess: "回复已发布", defaultFailure: "聚宝盆回复未提交")
            return (result.0, result.1, false)
        }
        let result = ordinaryReplyResult(data, location: location, status: status, topicID: topicID)
        return (result.0, result.1, false)
    }

    private static func ordinaryReplyResult(_ data: Data, location: URL, status: Int, topicID: Int) -> (Bool, String) {
        let result = NativeHTML.submitResult(data, status: status, defaultSuccess: "回复已发布", defaultFailure: "回复失败（HTTP \(status)）")
        if result.0 || location.path != "/topic/\(topicID)" || !(200..<300).contains(status) { return result }
        let flash = NativeHTML.flashMessage(in: data)
        let feedback = NativeHTML.feedbackMessage(in: data)
        let secondary = !flash.isEmpty ? flash : feedback.message
        if let anchor = location.fragment?.lowercased(), !anchor.isEmpty,
           let page = try? Community.parseTopic(data, at: location, requestedPage: 1) {
            let matched = page.replies.contains { reply in
                anchor == "reply-\(reply.id)" ||
                anchor == "reply_\(reply.id)" ||
                anchor == "reply\(reply.id)" ||
                anchor == "replyid-\(reply.id)" ||
                anchor == "replyid_\(reply.id)" ||
                anchor == "replyid\(reply.id)" ||
                anchor == "post-\(reply.id)" ||
                anchor == "post_\(reply.id)" ||
                anchor == "post\(reply.id)"
            }
            if matched {
                return (true, secondary.isEmpty ? "回复已发布" : "回复已发布（\(secondary)）")
            }
        }
        let isRedPacketFlash = flash.contains("红包") &&
            (flash.contains("不能领取自己的红包") || flash.contains("已领取") || flash.contains("已领完"))
        if isRedPacketFlash {
            return (true, "回复已发布（\(flash)）")
        }
        return result
    }

    static func toggleFavorite(topicID: Int, csrf: String) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf), ("topic_id", "\(topicID)")])
        let (data, _, status) = try await Community.post(Community.url("/topic_favorite"), contentType: enc.contentType, body: enc.body, referer: Community.url("/topic/\(topicID)"))
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "站内收藏状态已更新", defaultFailure: "操作失败（HTTP \(status)）")
    }

    static func donate(topicID: Int, csrf: String, requestKey: String, amount: Int) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf), ("topic_id", "\(topicID)"), ("request_key", requestKey), ("amount", "\(amount)")])
        let (data, _, status) = try await Community.post(Community.url("/donate"), contentType: enc.contentType, body: enc.body, referer: Community.url("/donate?topic_id=\(topicID)"))
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "打赏成功", defaultFailure: "打赏失败（HTTP \(status)）")
    }
}
