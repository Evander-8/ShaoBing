import Foundation
import libxml2

struct GachaPool {
    struct Draw: Identifiable {
        let id: String
        let label: String
        let csrf: String
        let cost: Int
    }
    struct Rate: Identifiable {
        let id: String
        let count: String
        let rate: String
    }
    struct Entry: Identifiable {
        let icon: String
        let name: String
        let rank: String
        var id: String { name + rank }
    }
    struct Group: Identifiable {
        let id: String
        let titles: [Entry]
    }
    var balance = ""
    var owned = ""
    var draws: [Draw] = []
    var rates: [Rate] = []
    var groups: [Group] = []
    var news: [String] = []
    var points: Int? { Int(balance.filter(\.isNumber)) }
    var total: Int { groups.reduce(0) { $0 + $1.titles.count } }

    static func load() async throws -> Self {
        let data = try await GachaHTTP.load(Community.url("/gacha"))
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Self {
        var page = Self()
        NativeHTML.withXML(data) { context, text in
            let stats = "//div[@class='gacha-sub-stats']/strong"
            page.balance = text("\(stats)[1]", nil)
            page.owned = text("\(stats)[2]", nil)
            for action in ["/gacha_pull", "/gacha_pull_10", "/gacha_pull_100"] {
                let path = "//div[@class='gacha-actions']//form[@action='\(action)']"
                let button = "\(path)//button[not(@disabled)]"
                let label = text("normalize-space(\(button))", nil)
                let csrf = text("\(path)//input[@name='_csrf']/@value", nil)
                if !label.isEmpty, !csrf.isEmpty, let cost = Int(text("\(button)/@data-cost", nil)), cost >= 0 {
                    page.draws.append(Draw(id: action, label: label, csrf: csrf, cost: cost))
                }
            }
            for node in NativeHTML.nodes("//*[contains(concat(' ',@class,' '),' gacha-pool-rarity ')]", in: context) {
                let label = text(".//*[@class='gacha-pool-rarity-label']", node)
                if !label.isEmpty {
                    page.rates.append(Rate(id: label, count: text(".//*[@class='gacha-pool-rarity-count']", node),
                                           rate: text(".//*[@class='gacha-pool-rarity-rate']", node)))
                }
            }
            for group in NativeHTML.nodes("//*[@class='gacha-all-titles']", in: context) {
                let entries = NativeHTML.nodes(".//*[@class='gacha-all-item']", in: context, on: group).map { node in
                    Entry(icon: text(".//*[@class='gacha-title-icon']", node), name: text(".//*[@class='gacha-title-name']", node),
                          rank: text(".//*[@class='gacha-title-rarity']", node))
                }
                page.groups.append(Group(id: text("./h3", group), titles: entries))
            }
            page.news = NativeHTML.nodes("//*[@class='gacha-good-news-item']", in: context).map { text("normalize-space(.)", $0) }
            let half = page.news.count / 2
            if half > 0, page.news.prefix(half) == page.news.dropFirst(half) { page.news.removeLast(half) }
        }
        guard !page.groups.isEmpty, !page.rates.isEmpty else { throw URLError(.cannotParseResponse) }
        return page
    }

    struct DrawResult: Identifiable {
        struct Item: Identifiable {
            let id: Int
            let icon: String
            let name: String
            let rank: String
            let quantity: String
            let detail: String
            let isNew: Bool
            let isEmpty: Bool
        }
        let id = UUID()
        let title: String
        let notice: String
        let items: [Item]
        var wonCount: Int { items.filter { !$0.isEmpty }.count }
        var emptyCount: Int { items.filter(\.isEmpty).count }
    }

    static func draw(_ draw: Draw) async throws -> DrawResult {
        guard ["/gacha_pull", "/gacha_pull_10", "/gacha_pull_100"].contains(draw.id), !draw.csrf.isEmpty else { throw URLError(.badURL) }
        let body = NativeFormEncoding.formURLEncoded([("_csrf", draw.csrf)])
        let response = try await Community.postForm(Community.url(draw.id), contentType: body.contentType, body: body.body, referer: Community.url("/gacha"))
        await FeedCache.shared.clear()
        let path = response.location.path.isEmpty ? "/" : response.location.path
        let diag = traceSummary(status: response.statusCode, path: path, trace: response.trace)
        if !(200..<300).contains(response.statusCode) || !path.hasPrefix("/gacha") {
            let flash = GachaHTTP.flash(response.data)
            let feedback = NativeHTML.feedbackMessage(in: response.data).message
            let detail = !flash.isEmpty ? flash : feedback
            throw GachaFailure(detail.isEmpty ? "\(GachaHTTP.uncertain)（\(diag)）" : detail)
        }
        return try parseResult(response.data, status: response.statusCode, path: path, trace: response.trace)
    }

    private static func traceSummary(status: Int, path: String, trace: [String]) -> String {
        let base = "HTTP \(status) · \(path)"
        return trace.isEmpty ? base : "\(base) · \(trace.joined(separator: " "))"
    }

    static func parseResult(_ data: Data, status: Int = 200, path: String = "/gacha", trace: [String] = []) throws -> DrawResult {
        var title = ""
        var items: [DrawResult.Item] = []
        NativeHTML.withXML(data) { context, text in
            title = text("normalize-space(//*[contains(concat(' ',normalize-space(@class),' '),' gacha-result ')]//h2)", nil)
            let cards = NativeHTML.nodes("//*[contains(concat(' ',normalize-space(@class),' '),' gacha-result-card ') or contains(concat(' ',normalize-space(@class),' '),' gacha-pull-10-item ') or contains(concat(' ',normalize-space(@class),' '),' gacha-pull-100-item ')]", in: context)
            for (index, node) in cards.enumerated() {
                let classes = " " + NativeHTML.attr(node, "class").split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
                let isSingle = classes.contains(" gacha-result-card ")
                let icon = text(isSingle ? ".//*[contains(@class,'gacha-result-icon')]" : ".//*[contains(@class,'gacha-pull-10-icon')]", node)
                let name = text(isSingle ? ".//*[contains(@class,'gacha-result-name')]" : ".//*[contains(@class,'gacha-pull-10-name')]", node)
                let rank = text(isSingle ? ".//*[contains(@class,'gacha-result-rarity')]" : ".//*[contains(@class,'gacha-pull-10-rarity')]", node)
                let quantity = text(isSingle ? ".//*[contains(@class,'gacha-result-quantity')]" : ".//*[contains(@class,'gacha-pull-10-quantity')]", node)
                let rawDetail = text(isSingle ? ".//*[contains(@class,'gacha-result-desc')]" : ".//*[contains(@class,'gacha-pull-10-expiry')]", node)
                let detail = rawDetail == "—" ? "" : rawDetail
                let isNew = !NativeHTML.nodes(isSingle ? ".//*[contains(@class,'gacha-result-new')]" : ".//*[contains(@class,'gacha-pull-10-new')]", in: context, on: node).isEmpty
                let isEmpty = classes.contains(" gacha-pull-10-empty ") || (name == "空" && (rank == "—" || rank.isEmpty))
                guard !name.isEmpty || !icon.isEmpty else { continue }
                items.append(DrawResult.Item(id: index, icon: icon, name: name.isEmpty ? "未知称号" : name, rank: rank,
                                             quantity: quantity, detail: detail, isNew: isNew, isEmpty: isEmpty))
            }
        }
        let flash = GachaHTTP.flash(data)
        if !items.isEmpty {
            return DrawResult(title: title.isEmpty ? "抽取结果" : title, notice: flash, items: items)
        }
        if !flash.isEmpty { throw GachaFailure(flash) }
        let feedback = NativeHTML.feedbackMessage(in: data)
        if !feedback.message.isEmpty { throw GachaFailure(feedback.message) }
        throw GachaFailure("\(GachaHTTP.uncertain)（\(traceSummary(status: status, path: path, trace: trace))）")
    }
}
