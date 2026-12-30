import Foundation
import libxml2

struct IdentifiableURL: Identifiable, Hashable {
    let url: URL
    var id: String { url.absoluteString }
}

struct WalletRedeemConfig: Equatable {
    let csrf: String
    let balance: String
    let notice: String
}

struct InviteCodesPage: Equatable {
    let csrf: String
    let unitCost: Int
    let summary: String
    let legacyLink: String
    let codes: [String]
    let emptyText: String
}

struct AttachmentActionConfig: Equatable {
    let csrf: String
    let expandCSRF: String
    let purchaseKey: String
    let expandButtonTitle: String
}

struct OAuthIntegrationInfo: Equatable {
    let quotaText: String
    let statusText: String
    let guideURL: URL?
}

struct OAuthHistoryItem: Identifiable, Equatable {
    let name: String
    let detail: String
    var id: String { "\(name)-\(detail)" }
}

enum Slice4Services {
    static func loadWalletRedeem() async throws -> WalletRedeemConfig {
        let (data, _) = try await Community.loadHTML(Community.url("/community_wallet"))
        return parseWalletRedeem(data)
    }

    static func parseWalletRedeem(_ data: Data) -> WalletRedeemConfig {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/community_wallet_redeem']")
        var balance = "0"
        var notice = ""
        NativeHTML.withXML(data) { _, text in
            let rawBal = text("//div[contains(@class,'community-wallet-balance')]/strong", nil).filter { $0.isNumber || $0 == "." || $0 == "," }
            if !rawBal.isEmpty { balance = rawBal }
            notice = text("normalize-space(//section[contains(@class,'community-wallet-hero')]//p)", nil)
        }
        return WalletRedeemConfig(csrf: hidden["_csrf"] ?? "", balance: balance, notice: notice)
    }

    static func redeemWalletCode(csrf: String, code: String) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([("_csrf", csrf), ("code", code.trimmingCharacters(in: .whitespacesAndNewlines))])
        let target = Community.url("/community_wallet_redeem")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: Community.url("/community_wallet"))
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "兑换请求已提交，请下拉刷新核对余额。", defaultFailure: "兑换失败（HTTP \(status)）")
    }

    static func loadInviteCodes(status: String = "all") async throws -> InviteCodesPage {
        let path = status == "all" ? "/invite_center?view=codes" : "/invite_center?view=codes&status=\(status)"
        let (data, _) = try await Community.loadHTML(Community.url(path))
        return parseInviteCodes(data)
    }

    static func parseInviteCodes(_ data: Data) -> InviteCodesPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[contains(@action,'/invite_center')]")
        let cost = Int(hidden["invite_center_cost"] ?? "") ?? 1000
        var summary = ""
        var legacy = ""
        var codes: [String] = []
        var emptyText = ""
        NativeHTML.withXML(data) { context, text in
            summary = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' invite-center-list-summary ')])", nil)
            emptyText = text("normalize-space(//*[contains(@class,'empty-state')])", nil)
            if let iObj = xmlXPathEvalExpression("//*[contains(@class,'invite-center-link-row')]//input[1] | //input[@readonly][1]", context) {
                defer { xmlXPathFreeObject(iObj) }
                if let set = iObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    legacy = NativeHTML.attr(node, "value")
                }
            }
            if let cObj = xmlXPathEvalExpression("//li[contains(@class,'invite-center-code')] | //*[contains(@class,'invite-center-code-item')]", context) {
                defer { xmlXPathFreeObject(cObj) }
                if let set = cObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let t = text("normalize-space(.)", set.nodeTab[i])
                        if !t.isEmpty { codes.append(t) }
                    }
                }
            }
        }
        return InviteCodesPage(csrf: hidden["_csrf"] ?? "", unitCost: cost, summary: summary, legacyLink: legacy, codes: codes, emptyText: emptyText)
    }

    static func buyInviteCodes(csrf: String, cost: Int, quantity: Int) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([
            ("_csrf", csrf),
            ("invite_center_cost", "\(cost)"),
            ("invite_center_quantity", "\(quantity)")
        ])
        let target = Community.url("/invite_center?view=codes")
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "购买请求已提交，请刷新核对邀请码。", defaultFailure: "购买失败（HTTP \(status)）")
    }

    static func loadAttachmentConfig(userID: Int, path: String) async throws -> AttachmentActionConfig {
        let (data, _) = try await Community.loadHTML(Community.url(path))
        return parseAttachmentConfig(data)
    }

    static func parseAttachmentConfig(_ data: Data) -> AttachmentActionConfig {
        let expandHidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[contains(@class,'attachment-upload-storage-form')]")
        let batchHidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[contains(@class,'attachment-upload-batch-form')]")
        var btnTitle = ""
        NativeHTML.withXML(data) { _, text in
            btnTitle = text("normalize-space(//form[contains(@class,'attachment-upload-storage-form')]//button[1])", nil)
        }
        return AttachmentActionConfig(
            csrf: batchHidden["_csrf"] ?? expandHidden["_csrf"] ?? "",
            expandCSRF: expandHidden["_csrf"] ?? "",
            purchaseKey: expandHidden["purchase_key"] ?? "",
            expandButtonTitle: btnTitle
        )
    }

    static func expandAttachmentStorage(config: AttachmentActionConfig, referer: URL) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([
            ("_csrf", config.expandCSRF),
            ("attachment_upload_action", "expand"),
            ("purchase_key", config.purchaseKey)
        ])
        let (data, _, status) = try await Community.post(Community.url("/attachment_upload_action"), contentType: enc.contentType, body: enc.body, referer: referer)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "扩容成功，请刷新空间信息。", defaultFailure: "扩容失败（HTTP \(status)）")
    }

    static func refundOrder(actionPath: String, csrf: String, kind: String, orderID: String, reason: String) async throws -> (Bool, String) {
        let enc = NativeFormEncoding.formURLEncoded([
            ("_csrf", csrf),
            ("kind", kind),
            ("order_id", orderID),
            ("refund_reason", reason.trimmingCharacters(in: .whitespacesAndNewlines))
        ])
        let target = Community.url(actionPath.isEmpty ? "/my_orders?side=sell&type=all" : actionPath)
        let (data, _, status) = try await Community.post(target, contentType: enc.contentType, body: enc.body, referer: target)
        return NativeHTML.submitResult(data, status: status, defaultSuccess: "退款已提交，请刷新订单列表。", defaultFailure: "退款失败（HTTP \(status)）")
    }

    static func loadOAuthIntegration() async throws -> OAuthIntegrationInfo {
        let (data, location) = try await Community.loadHTML(Community.url("/forum_oauth_apps?view=integration"))
        return parseOAuthIntegration(data, at: location)
    }

    static func parseOAuthIntegration(_ data: Data, at url: URL) -> OAuthIntegrationInfo {
        var quota = ""
        var status = ""
        var guide: URL?
        NativeHTML.withXML(data) { _, text in
            let body = text("normalize-space(//*[contains(@class,'forum-oauth-panel')])", nil)
            if let r = body.range(of: #"已使用\s*\d+\s*/\s*\d+\s*个名额"#, options: .regularExpression) {
                quota = String(body[r])
            }
            if body.contains("尚未提交接入申请") { status = "尚未提交接入申请" }
            let href = text("//*[contains(@class,'forum-oauth-panel')]//a[contains(@href,'guide')]/@href", nil)
            if !href.isEmpty, let u = URL(string: href, relativeTo: url)?.absoluteURL, ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
                guide = u
            }
        }
        return OAuthIntegrationInfo(quotaText: quota, statusText: status, guideURL: guide)
    }

    static func loadOAuthHistory() async throws -> [OAuthHistoryItem] {
        let (data, _) = try await Community.loadHTML(Community.url("/forum_oauth_apps?view=history"))
        return parseOAuthHistory(data)
    }

    static func parseOAuthHistory(_ data: Data) -> [OAuthHistoryItem] {
        var items: [OAuthHistoryItem] = []
        NativeHTML.withXML(data) { context, text in
            guard let obj = xmlXPathEvalExpression("//li[contains(concat(' ',normalize-space(@class),' '),' forum-oauth-client ')]", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let li = set.nodeTab[i]!
                let name = text("normalize-space(.//strong[1])", li)
                let raw = text("normalize-space(.)", li)
                let detail = raw.replacingOccurrences(of: name, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    items.append(OAuthHistoryItem(name: name, detail: detail))
                }
            }
        }
        return items
    }
}
