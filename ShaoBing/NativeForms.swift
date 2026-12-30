import Foundation
import libxml2

struct FormField: Equatable {
    let name: String
    let value: String
    var filename: String? = nil
    var mimeType: String? = nil
    var fileData: Data? = nil
}

struct SelectOption: Identifiable, Hashable {
    let value: String
    let label: String
    var id: String { value }
}

enum NativeFormEncoding {
    static func formURLEncoded(_ fields: [(String, String)]) -> (contentType: String, body: Data) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._* ")
        let encoded = fields.map { key, value -> String in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed)?.replacingOccurrences(of: " ", with: "+") ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed)?.replacingOccurrences(of: " ", with: "+") ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return ("application/x-www-form-urlencoded; charset=UTF-8", Data(encoded.utf8))
    }

    static func multipart(_ parts: [FormField], boundary: String = "ShaoBingForm-\(UUID().uuidString)") -> (contentType: String, body: Data) {
        var body = Data()
        for part in parts {
            body.append(Data("--\(boundary)\r\n".utf8))
            if let fileData = part.fileData, let filename = part.filename {
                let safeName = filename.replacingOccurrences(of: "\"", with: "_")
                let mime = part.mimeType ?? "application/octet-stream"
                body.append(Data("Content-Disposition: form-data; name=\"\(part.name)\"; filename=\"\(safeName)\"\r\n".utf8))
                body.append(Data("Content-Type: \(mime)\r\n\r\n".utf8))
                body.append(fileData)
                body.append(Data("\r\n".utf8))
            } else {
                body.append(Data("Content-Disposition: form-data; name=\"\(part.name)\"\r\n\r\n".utf8))
                body.append(Data(part.value.utf8))
                body.append(Data("\r\n".utf8))
            }
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return ("multipart/form-data; boundary=\(boundary)", body)
    }
}

enum NativeHTML {
    private static let jsonLock = NSLock()
    private static let sharedDecoder = JSONDecoder()
    private static let sharedEncoder = JSONEncoder()

    static func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        jsonLock.lock()
        defer { jsonLock.unlock() }
        return try sharedDecoder.decode(type, from: data)
    }

    static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        jsonLock.lock()
        defer { jsonLock.unlock() }
        return try sharedEncoder.encode(value)
    }

    static func withXML(_ data: Data, _ body: (xmlXPathContextPtr, (String, xmlNodePtr?) -> String) -> Void) {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue
        guard let doc = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(options))
        }) else { return }
        defer { xmlFreeDoc(doc) }
        guard let context = xmlXPathNewContext(doc) else { return }
        defer { xmlXPathFreeContext(context) }

        func text(_ expr: String, on node: xmlNodePtr? = nil) -> String {
            let prev = context.pointee.node
            if let node { context.pointee.node = node }
            defer { if node != nil { context.pointee.node = prev } }
            guard let res = xmlXPathEvalExpression("string(\(expr))", context) else { return "" }
            defer { xmlXPathFreeObject(res) }
            guard let val = res.pointee.stringval else { return "" }
            return String(cString: val).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        body(context, text)
    }

    static func attr(_ node: xmlNodePtr, _ key: String) -> String {
        guard let ptr = xmlGetProp(node, key) else { return "" }
        defer { xmlFree(ptr) }
        return String(cString: ptr)
    }

    static func hiddenFields(in data: Data, formXPath: String = "//form") -> [String: String] {
        var result: [String: String] = [:]
        withXML(data) { context, _ in
            guard let fObj = xmlXPathEvalExpression("\(formXPath)//input[@type='hidden' and @name]", context) else { return }
            defer { xmlXPathFreeObject(fObj) }
            guard let set = fObj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let node = set.nodeTab[i]!
                let name = attr(node, "name")
                if !name.isEmpty && result[name] == nil {
                    result[name] = attr(node, "value")
                }
            }
        }
        return result
    }

    static func selectOptions(in data: Data, selectName: String) -> [SelectOption] {
        var options: [SelectOption] = []
        withXML(data) { context, text in
            guard let obj = xmlXPathEvalExpression("//select[@name='\(selectName)']/option", context) else { return }
            defer { xmlXPathFreeObject(obj) }
            guard let set = obj.pointee.nodesetval?.pointee else { return }
            for i in 0..<Int(set.nodeNr) {
                let node = set.nodeTab[i]!
                let value = attr(node, "value")
                let label = text("normalize-space(.)", node)
                if !label.isEmpty {
                    options.append(SelectOption(value: value, label: label))
                }
            }
        }
        return options
    }

    static func feedbackMessage(in data: Data) -> (message: String, isError: Bool) {
        var message = ""
        var isError = false
        withXML(data) { context, text in
            let errorPaths = [
                "//*[contains(concat(' ',normalize-space(@class),' '),' flash-error ') or contains(concat(' ',normalize-space(@class),' '),' alert-error ') or contains(concat(' ',normalize-space(@class),' '),' form-error ') or contains(concat(' ',normalize-space(@class),' '),' error-banner ') or contains(concat(' ',normalize-space(@class),' '),' error-message ') or @role='alert']"
            ]
            for path in errorPaths {
                let t = text("normalize-space(\(path))", nil)
                if !t.isEmpty {
                    message = t
                    isError = true
                    return
                }
            }
            let noticePaths = [
                "//*[contains(concat(' ',normalize-space(@class),' '),' flash-success ') or contains(concat(' ',normalize-space(@class),' '),' flash ') or contains(concat(' ',normalize-space(@class),' '),' alert ') or contains(concat(' ',normalize-space(@class),' '),' notice-banner ') or contains(concat(' ',normalize-space(@class),' '),' points-rewards-result ')]"
            ]
            for path in noticePaths {
                let t = text("normalize-space(\(path))", nil)
                if !t.isEmpty {
                    message = t
                    isError = t.contains("失败") || t.contains("错误") || t.contains("不足") || t.contains("无效")
                    return
                }
            }
        }
        return (message, isError)
    }

    static func parseOKFlag(_ raw: Any?) -> Bool? {
        switch raw {
        case let value as Bool: return value
        case let value as NSNumber:
            if value.intValue == 1 && value.doubleValue == 1 { return true }
            if value.intValue == 0 && value.doubleValue == 0 { return false }
            return nil
        case let value as String:
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true": return true
            case "0", "false": return false
            default: return nil
            }
        default: return nil
        }
    }

    static func flashMessage(in data: Data) -> String {
        var message = ""
        withXML(data) { _, text in
            let script = text("//script[contains(.,'window.__pageFlash') and not(@src)]", nil)
            guard let start = script.range(of: "window.__pageFlash"), let eq = script[start.upperBound...].firstIndex(of: "=") else { return }
            let value = script[script.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.first == "\"" else { return }
            for end in value.indices.dropFirst() where value[end] == "\"" {
                if let decoded = try? decodeJSON(String.self, from: Data(value[...end].utf8)) {
                    message = decoded
                    break
                }
            }
        }
        return message
    }

    static func submitResult(_ data: Data, status: Int, defaultSuccess: String, defaultFailure: String? = nil) -> (Bool, String) {
        let httpOK = (200..<300).contains(status)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ok = parseOKFlag(json["ok"]) {
            let parts = [json["message"], json["tip"], json["error"]]
                .compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var unique: [String] = []
            for part in parts where !unique.contains(part) { unique.append(part) }
            let succeeded = httpOK && ok
            let message = unique.isEmpty
                ? (succeeded ? defaultSuccess : (defaultFailure ?? "操作失败（HTTP \(status)）"))
                : unique.joined(separator: "，")
            return (succeeded, message)
        }
        guard httpOK else { return (false, defaultFailure ?? "操作失败（HTTP \(status)）") }
        let feedback = feedbackMessage(in: data)
        guard !feedback.isError else { return (false, feedback.message) }
        let flash = flashMessage(in: data)
        let message = flash.isEmpty ? feedback.message : flash
        let failures = ["失败", "错误", "不足", "无效", "无权", "禁止", "不能", "无法", "未成功", "未完成", "过期", "登录", "未能", "超限", "不允许", "请先", "不可", "未删除", "未保存"]
        if failures.contains(where: message.contains) { return (false, message) }
        let confirmations = ["成功", "已完成", "已保存", "已更新", "已提交", "已发布", "已删除", "已取消", "已收藏", "已添加", "已移除", "已打赏"]
        if confirmations.contains(where: message.contains) { return (true, message) }
        return (false, "未能确认操作结果，请先刷新核对，避免重复提交")
    }
}

struct PointsCheckPage: Equatable {
    let action: String
    let hiddenFields: [String: String]
    let feeRate: Int
    let notes: [String]
    let recordsTitle: String
    let records: [String]
    let emptyText: String
    let requiresCaptcha: Bool

    var csrf: String { hiddenFields["_csrf"] ?? "" }
}

struct CheckSubmitResult: Equatable {
    let succeeded: Bool
    let message: String
    let codes: [String]
}

enum PointsCheckService {
    static func load(userID: Int, mode: PointsViewKind) async throws -> PointsCheckPage {
        let (data, _) = try await Community.loadHTML(Community.url(mode.path(userID)))
        return parse(data, mode: mode)
    }

    static func parse(_ data: Data, mode: PointsViewKind) -> PointsCheckPage {
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: "//form[@action='/points_rewards_check']")
        let action = hidden["check_action"] ?? (mode == .redeem ? "redeem" : "issue")
        let rate = Int(hidden["rate"] ?? "") ?? 5
        var notes: [String] = []
        var recordsTitle = ""
        var records: [String] = []
        var emptyText = ""
        var requiresCaptcha = false

        NativeHTML.withXML(data) { context, text in
            if let nObj = xmlXPathEvalExpression("//*[contains(@class,'points-rewards-notes')]/span", context) {
                defer { xmlXPathFreeObject(nObj) }
                if let set = nObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let t = text("normalize-space(.)", set.nodeTab[i])
                        if !t.isEmpty { notes.append(t) }
                    }
                }
            }
            recordsTitle = text("normalize-space(//section[contains(@class,'points-rewards-check')]/b)", nil)
            emptyText = text("normalize-space(//*[contains(@class,'profile-empty-state') or contains(@class,'empty-state')])", nil)
            if let rObj = xmlXPathEvalExpression("//section[contains(@class,'points-rewards-check')]//li[not(contains(@class,'empty-state'))] | //ul[contains(@class,'points-rewards-check-list')]//li", context) {
                defer { xmlXPathFreeObject(rObj) }
                if let set = rObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let t = text("normalize-space(.)", set.nodeTab[i])
                        if !t.isEmpty { records.append(t) }
                    }
                }
            }
            let rawForm = text("normalize-space(//form[@action='/points_rewards_check'])", nil)
            requiresCaptcha = rawForm.contains("点击开始验证") || rawForm.lowercased().contains("captcha")
        }

        return PointsCheckPage(
            action: action,
            hiddenFields: hidden,
            feeRate: rate,
            notes: notes,
            recordsTitle: recordsTitle,
            records: records,
            emptyText: emptyText,
            requiresCaptcha: requiresCaptcha
        )
    }

    static func feeCalculation(units: Int, quantity: Int, ratePercent: Int) -> (facePerUnit: Int, faceTotal: Int, feeTotal: Int, grandTotal: Int) {
        let safeUnits = max(0, units)
        let safeQty = max(0, quantity)
        let facePerUnit = safeUnits * 1000
        let faceTotal = facePerUnit * safeQty
        let feeTotal = (faceTotal * max(0, ratePercent)) / 100
        return (facePerUnit, faceTotal, feeTotal, faceTotal + feeTotal)
    }

    static func submit(page: PointsCheckPage, userID: Int, mode: PointsViewKind, units: Int = 1, quantity: Int = 1, code: String = "") async throws -> CheckSubmitResult {
        var fields: [(String, String)] = []
        for (key, value) in page.hiddenFields.sorted(by: { $0.key < $1.key }) {
            fields.append((key, value))
        }
        if mode == .issue {
            fields.append(("units", String(units)))
            fields.append(("quantity", String(quantity)))
        } else {
            fields.append(("code", code.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let encoded = NativeFormEncoding.formURLEncoded(fields)
        let referer = Community.url(mode.path(userID))
        let (data, _, status) = try await Community.post(
            Community.url("/points_rewards_check"),
            contentType: encoded.contentType,
            body: encoded.body,
            referer: referer
        )
        return parseSubmitResult(data, statusCode: status)
    }

    static func parseSubmitResult(_ data: Data, statusCode: Int) -> CheckSubmitResult {
        var codes: [String] = []
        NativeHTML.withXML(data) { context, text in
            if let cObj = xmlXPathEvalExpression("//*[contains(@class,'points-rewards-check')]//code | //textarea[contains(@class,'points-rewards')] | //pre", context) {
                defer { xmlXPathFreeObject(cObj) }
                if let set = cObj.pointee.nodesetval?.pointee {
                    for i in 0..<Int(set.nodeNr) {
                        let raw = text(".", set.nodeTab[i])
                        if !raw.isEmpty {
                            for line in raw.components(separatedBy: .newlines) {
                                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty && !codes.contains(trimmed) {
                                    codes.append(trimmed)
                                }
                            }
                        }
                    }
                }
            }
        }
        let feedback = NativeHTML.feedbackMessage(in: data)
        let ok = statusCode < 400 && !feedback.isError
        let msg = feedback.message.isEmpty
            ? (ok ? (codes.isEmpty ? "操作已提交，请核对上方最新记录。" : "支票已生成，请立即保存兑换码。") : "操作失败（HTTP \(statusCode)）")
            : feedback.message
        return CheckSubmitResult(succeeded: ok, message: msg, codes: codes)
    }
}

enum TopicSpecialType: String, CaseIterable, Identifiable {
    case none = ""
    case lottery = "lottery"
    case redPacket = "red_packet"
    case virtualCard = "virtual_card"
    case jubaopen = "jubaopen"

    var id: String { rawValue.isEmpty ? "none" : rawValue }
    var title: String {
        switch self {
        case .none: "普通"
        case .lottery: "抽奖"
        case .redPacket: "红包"
        case .virtualCard: "发卡"
        case .jubaopen: "聚宝盆"
        }
    }
}

struct LotteryPrizeDraft: Identifiable, Equatable {
    let id = UUID()
    var name: String = ""
    var type: String = "points"
    var quantity: String = "1"
    var value: String = ""
}

struct TopicComposerConfig: Equatable {
    let hiddenFields: [String: String]
    let forums: [SelectOption]
    let uploadPath: String
    let maxUploadMB: Int
    var replyOrders: [SelectOption] = []
    var initialReplyOrder = ""

    var csrf: String { hiddenFields["_csrf"] ?? "" }

    static func attachments(csrf: String) -> Self {
        Self(hiddenFields: ["_csrf": csrf], forums: [], uploadPath: "/attachment_upload", maxUploadMB: 20)
    }
}

struct UploadedAttachmentResult: Equatable {
    let url: String
    let markdown: String
}

struct TopicSubmitResult: Equatable {
    let succeeded: Bool
    let topicID: Int?
    let topicTitle: String
    let message: String
}

enum TopicComposerService {
    static func load() async throws -> TopicComposerConfig {
        let (data, _) = try await Community.loadHTML(Community.url("/topic_edit"))
        return parse(data)
    }

    static func parse(_ data: Data) -> TopicComposerConfig {
        let form = "//form[.//textarea[@name='body'] and (@enctype='multipart/form-data' or .//input[@name='title'])]"
        let hidden = NativeHTML.hiddenFields(in: data, formXPath: form)
        var orders: [SelectOption] = []
        var selectedOrder = ""
        var forums = NativeHTML.selectOptions(in: data, selectName: "forum_id")
        if forums.isEmpty {
            forums = Forum.all.filter { $0.id != 9 }.map { SelectOption(value: "\($0.id)", label: $0.title) }
        }
        var uploadPath = "/attachment_upload"
        var maxMB = 20
        NativeHTML.withXML(data) { context, text in
            for option in NativeHTML.nodes("\(form)//select[@name='reply_order' and not(@disabled)]/option[not(@disabled)]", in: context) {
                let value = NativeHTML.attr(option, "value")
                let label = text("normalize-space(.)", option)
                guard !value.isEmpty, !label.isEmpty else { continue }
                orders.append(SelectOption(value: value, label: label))
                if xmlHasProp(option, "selected") != nil { selectedOrder = value }
            }
            if let uObj = xmlXPathEvalExpression("//*[@data-upload-url][1]", context) {
                defer { xmlXPathFreeObject(uObj) }
                if let set = uObj.pointee.nodesetval?.pointee, set.nodeNr > 0, let node = set.nodeTab[0] {
                    let raw = NativeHTML.attr(node, "data-upload-url")
                    if raw.hasPrefix("/") { uploadPath = raw }
                    if let parsedMB = Int(NativeHTML.attr(node, "data-upload-max-mb")), parsedMB > 0 {
                        maxMB = parsedMB
                    }
                }
            }
        }
        return TopicComposerConfig(hiddenFields: hidden, forums: forums, uploadPath: uploadPath, maxUploadMB: maxMB,
                                   replyOrders: orders, initialReplyOrder: selectedOrder.isEmpty ? orders.first?.value ?? "" : selectedOrder)
    }

    static func buildParts(
        config: TopicComposerConfig,
        replyOrder: String,
        forumID: String,
        title: String,
        body: String,
        privateReplies: Bool,
        specialType: TopicSpecialType,
        pollEnabled: Bool,
        pollAllowMultiple: String,
        pollMaxChoices: String,
        pollCloseDays: String,
        pollAutoReply: String,
        pollOptions: [String],
        lotteryDrawAt: String,
        lotteryParticipantTarget: String,
        lotteryMinReplyChars: String,
        lotteryCaptchaRequired: Bool,
        lotteryPrizes: [LotteryPrizeDraft],
        jubaopenDays: String,
        redPacketType: String,
        redPacketApprovalCondition: String,
        redPacketSettlementDays: String,
        redPacketCount: String,
        redPacketFixedAmount: String,
        redPacketTotalAmount: String,
        cardName: String,
        cardCurrency: String,
        cardPrice: String,
        cardLimit: String,
        cardAutoReply: Bool,
        cardAutoReplyContent: String,
        cardValues: String
    ) -> [FormField] {
        var parts: [FormField] = []
        var hidden = config.hiddenFields
        if config.replyOrders.contains(where: { $0.value == replyOrder }) { hidden["reply_order"] = replyOrder }
        for (key, value) in hidden.sorted(by: { $0.key < $1.key }) {
            parts.append(FormField(name: key, value: value))
        }
        parts.append(FormField(name: "forum_id", value: forumID))
        parts.append(FormField(name: "title", value: title.trimmingCharacters(in: .whitespacesAndNewlines)))
        parts.append(FormField(name: "body", value: body))
        if privateReplies {
            parts.append(FormField(name: "private_replies_enabled", value: "1"))
        }
        if specialType != .none {
            parts.append(FormField(name: "topic_special_type", value: specialType.rawValue))
        }

        switch specialType {
        case .none:
            break
        case .lottery:
            parts.append(FormField(name: "lottery_draw_at", value: lotteryDrawAt))
            if !lotteryParticipantTarget.isEmpty {
                parts.append(FormField(name: "lottery_participant_target", value: lotteryParticipantTarget))
            }
            parts.append(FormField(name: "lottery_min_reply_chars", value: lotteryMinReplyChars))
            if lotteryCaptchaRequired {
                parts.append(FormField(name: "lottery_reply_captcha_required", value: "1"))
            }
            for prize in lotteryPrizes where !prize.name.trimmingCharacters(in: .whitespaces).isEmpty {
                parts.append(FormField(name: "lottery_prize_name[]", value: prize.name))
                parts.append(FormField(name: "lottery_prize_type[]", value: prize.type))
                parts.append(FormField(name: "lottery_prize_quantity[]", value: prize.quantity))
                parts.append(FormField(name: "lottery_prize_value[]", value: prize.value))
            }
        case .jubaopen:
            parts.append(FormField(name: "jubaopen_days", value: jubaopenDays))
        case .redPacket:
            parts.append(FormField(name: "red_packet_type", value: redPacketType))
            parts.append(FormField(name: "red_packet_settlement_days", value: redPacketSettlementDays))
            parts.append(FormField(name: "red_packet_count", value: redPacketCount))
            if redPacketType == "discussion" {
                parts.append(FormField(name: "red_packet_approval_condition", value: redPacketApprovalCondition))
                parts.append(FormField(name: "red_packet_fixed_amount", value: redPacketFixedAmount))
            } else {
                parts.append(FormField(name: "red_packet_total_amount", value: redPacketTotalAmount))
            }
        case .virtualCard:
            parts.append(FormField(name: "virtual_card_name", value: cardName))
            parts.append(FormField(name: "virtual_card_currency", value: cardCurrency))
            parts.append(FormField(name: "virtual_card_price", value: cardPrice))
            parts.append(FormField(name: "virtual_card_purchase_limit", value: cardLimit))
            if cardAutoReply {
                parts.append(FormField(name: "virtual_card_auto_reply", value: "1"))
                parts.append(FormField(name: "virtual_card_auto_reply_content", value: cardAutoReplyContent))
            }
            parts.append(FormField(name: "virtual_card_values", value: cardValues))
        }

        if pollEnabled {
            parts.append(FormField(name: "poll_enabled", value: "1"))
            parts.append(FormField(name: "poll_allow_multiple", value: pollAllowMultiple))
            parts.append(FormField(name: "poll_max_choices", value: pollMaxChoices))
            parts.append(FormField(name: "poll_close_days", value: pollCloseDays))
            parts.append(FormField(name: "poll_auto_reply", value: pollAutoReply))
            for option in pollOptions.prefix(20) {
                let trimmed = option.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    parts.append(FormField(name: "poll_options[]", value: trimmed))
                }
            }
        }
        return parts
    }

    static func uploadAttachment(config: TopicComposerConfig, data: Data, filename: String, mimeType: String, original: Bool) async throws -> UploadedAttachmentResult {
        var parts = [
            FormField(name: "_csrf", value: config.csrf),
            FormField(name: "attachment", value: "", filename: filename, mimeType: mimeType, fileData: data),
            FormField(name: "attachment_original_name", value: filename)
        ]
        if original {
            parts.append(FormField(name: "attachment_original", value: "1"))
        }
        let encoded = NativeFormEncoding.multipart(parts)
        let (respData, _, status) = try await Community.post(
            Community.url(config.uploadPath),
            contentType: encoded.contentType,
            body: encoded.body,
            referer: Community.url("/topic_edit"),
            ajax: true
        )
        guard status == 200 else {
            let msg = (try? JSONSerialization.jsonObject(with: respData) as? [String: Any])?["error"] as? String
                ?? (try? JSONSerialization.jsonObject(with: respData) as? [String: Any])?["message"] as? String
                ?? "上传失败（HTTP \(status)）"
            throw NSError(domain: "ShaoBingUpload", code: status, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        guard let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
            throw NSError(domain: "ShaoBingUpload", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解析上传结果"])
        }
        let item = (json["attachment"] as? [String: Any]) ?? (json["data"] as? [String: Any]) ?? json
        let url = (item["url"] as? String) ?? (item["src"] as? String) ?? (json["url"] as? String) ?? ""
        let markdown = (item["markdown"] as? String) ?? (item["code"] as? String) ?? (url.isEmpty ? "" : "![\(filename)](\(url))")
        guard !markdown.isEmpty else {
            let msg = (json["error"] as? String) ?? (json["message"] as? String) ?? "服务器未返回附件地址"
            throw NSError(domain: "ShaoBingUpload", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return UploadedAttachmentResult(url: url, markdown: markdown)
    }

    static func submit(parts: [FormField], fallbackTitle: String) async throws -> TopicSubmitResult {
        let encoded = NativeFormEncoding.multipart(parts)
        let (data, location, status) = try await Community.post(
            Community.url("/topic_edit"),
            contentType: encoded.contentType,
            body: encoded.body,
            referer: Community.url("/topic_edit")
        )
        if location.path.hasPrefix("/topic/"), let id = Int(location.path.dropFirst(7)), id > 0 {
            return TopicSubmitResult(succeeded: true, topicID: id, topicTitle: fallbackTitle, message: "发布成功")
        }
        let feedback = NativeHTML.feedbackMessage(in: data)
        let message = feedback.message.isEmpty ? "发布未成功（HTTP \(status)），请检查标题、正文或表单选项。" : feedback.message
        return TopicSubmitResult(succeeded: false, topicID: nil, topicTitle: fallbackTitle, message: message)
    }
}
