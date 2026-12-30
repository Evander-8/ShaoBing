import Foundation
import libxml2

enum GachaMarketTab: String, CaseIterable {
    case sale = "/gacha_market"
    case mine = "/gacha_market_mine"
    case orders = "/gacha_market_orders"

    var title: String {
        switch self {
        case .sale: "在售列表"
        case .mine: "我的交易"
        case .orders: "交易流水"
        }
    }
}

struct GachaMarketQuery: Equatable {
    var tab: GachaMarketTab = .sale
    var search = ""
    var rarity = ""
    var sort = "latest"
    var page = 1

    var url: URL {
        let base = Community.url(tab.rawValue)
        var fields: [(String, String)] = []
        if tab == .sale && (!search.isEmpty || !rarity.isEmpty || sort != "latest") {
            fields = [("a", "gacha_market"), ("q", search), ("rarity", rarity), ("sort", sort)]
        }
        if page > 1 { fields.append(("p", String(page))) }
        guard !fields.isEmpty, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        components.percentEncodedQuery = String(decoding: NativeFormEncoding.formURLEncoded(fields).body, as: UTF8.self)
        return components.url ?? base
    }
}

struct GachaMarketRequest: Identifiable {
    let id = UUID()
    let action: String
    let fields: [(String, String)]
    let verb: String
    let message: String

    static func total(_ quantity: Int, _ price: Int) -> Int? {
        guard quantity > 0, price > 0, price <= Int.max / quantity else { return nil }
        return quantity * price
    }
}

struct GachaMarketRow: Identifiable {
    let id = UUID()
    let icon: String
    let name: String
    let rarity: String
    let serial: String
    let detail: String
    let amount: String
    let caption: String
    let status: String
    let price: Int
    let limit: Int
    let hidden: [(String, String)]

    var title: String { serial.isEmpty ? name : "\(name) \(serial)" }

    func purchase(_ quantity: Int) -> GachaMarketRequest? {
        guard !hidden.isEmpty, quantity <= limit, let total = GachaMarketRequest.total(quantity, price) else { return nil }
        return GachaMarketRequest(action: "/gacha_market_buy", fields: hidden + [("quantity", String(quantity))],
                                  verb: "购买", message: "\(title)\n\(quantity) 个 × \(price) 积分，合计 \(total) 积分")
    }

    var cancellation: GachaMarketRequest? {
        guard !hidden.isEmpty, limit == 0 else { return nil }
        return GachaMarketRequest(action: "/gacha_market_cancel", fields: hidden, verb: "撤回",
                                  message: "\(title)\n\(detail)\n\(amount) · \(caption)\n撤回后将退回剩余称号。")
    }
}

struct GachaMarketPublisher {
    struct Instance: Decodable, Identifiable {
        let id: Int
        let serial: String
    }

    struct Title: Identifiable {
        let id: String
        let name: String
        let rarity: String
        let stock: Int
        let instances: [Instance]
        var isUR: Bool { rarity == "UR" }
    }

    let hidden: [(String, String)]
    let titles: [Title]
    let durations: [SelectOption]
    let defaultDuration: String
    let maxQuantity: Int
    let maxPrice: Int

    func request(titleID: String, instanceID: Int?, quantity: Int, price: Int, duration: String) -> GachaMarketRequest? {
        guard let title = titles.first(where: { $0.id == titleID }),
              let term = durations.first(where: { $0.value == duration }),
              quantity <= min(title.stock, maxQuantity), price <= maxPrice,
              let total = GachaMarketRequest.total(quantity, price) else { return nil }
        var fields = hidden + [("title_id", titleID)]
        var name = title.name
        if title.isUR {
            guard quantity == 1, let instance = title.instances.first(where: { $0.id == instanceID }) else { return nil }
            fields.append(("instance_id", String(instance.id)))
            fields.append(("jubaopen_confirm", "1"))
            name += " #\(instance.serial)"
        }
        fields += [("quantity", String(quantity)), ("unit_price", String(price)), ("duration_hours", duration)]
        return GachaMarketRequest(action: "/gacha_market_publish", fields: fields, verb: "发布",
                                  message: "\(name) · \(term.label)\n\(quantity) 个 × \(price) 积分，合计 \(total) 积分\n发布后称号将立即托管。" + (title.isUR ? "\n交易佩戴中的 UR 会取消佩戴权益，进行中的聚宝盆活动将失去收益。" : ""))
    }
}

struct GachaMarketContent {
    let id = UUID()
    let summary: String
    let note: String
    let rows: [GachaMarketRow]
    let empty: String
    let publisher: GachaMarketPublisher?
    let rarities: [SelectOption]
    let sorts: [SelectOption]
    let page: Int
    let pages: [Int]

    enum ReadError: LocalizedError {
        case invalid
        var errorDescription: String? { "交易页面或表单不完整，请刷新后重试。" }
    }

    static func parse(_ data: Data, query: GachaMarketQuery) throws -> Self {
        var result: Self?
        NativeHTML.withXML(data) { context, text in
            func nodes(_ xpath: String, _ node: xmlNodePtr? = nil) -> [xmlNodePtr] {
                NativeHTML.nodes(xpath, in: context, on: node)
            }
            func options(_ name: String, _ form: xmlNodePtr) -> [SelectOption] {
                nodes(".//select[@name='\(name)']/option[not(@disabled)]", form).map {
                    SelectOption(value: NativeHTML.attr($0, "value"), label: text("normalize-space(.)", $0))
                }
            }
            func hidden(_ form: xmlNodePtr, required: [String]) -> [(String, String)]? {
                let fields = nodes(".//input[@type='hidden' and @name and not(@disabled)]", form).map {
                    (NativeHTML.attr($0, "name"), NativeHTML.attr($0, "value"))
                }
                guard required.allSatisfy({ key in fields.contains { $0.0 == key && !$0.1.isEmpty } }) else { return nil }
                return fields
            }
            func publisher(_ form: xmlNodePtr) -> GachaMarketPublisher? {
                let durations = options("duration_hours", form)
                guard let fields = hidden(form, required: ["_csrf"]),
                      let maxPrice = Int(text(".//input[@name='unit_price']/@max", form)), maxPrice > 0,
                      let maxQuantity = Int(text(".//input[@name='quantity']/@max", form)), maxQuantity > 0,
                      let first = durations.first else { return nil }
                let selected = text(".//select[@name='duration_hours']/option[@selected]/@value", form)
                var titles: [GachaMarketPublisher.Title] = []
                for node in nodes(".//select[@name='title_id']/option[not(@disabled) and @value!='']", form) {
                    let id = NativeHTML.attr(node, "value")
                    let name = NativeHTML.attr(node, "data-title")
                    let rarity = NativeHTML.attr(node, "data-rarity").uppercased()
                    let available = text("normalize-space(.)", node).components(separatedBy: "可出售").last ?? ""
                    guard !name.isEmpty, !rarity.isEmpty,
                          let stock = Int(available.filter(\.isNumber)) else { return nil }
                    let json = NativeHTML.attr(node, "data-instances")
                    let instances = (try? NativeHTML.decodeJSON([GachaMarketPublisher.Instance].self, from: Data(json.utf8))) ?? []
                    titles.append(.init(id: id, name: name, rarity: rarity, stock: stock, instances: instances))
                }
                return GachaMarketPublisher(hidden: fields, titles: titles, durations: durations,
                                            defaultDuration: selected.isEmpty ? first.value : selected,
                                            maxQuantity: maxQuantity, maxPrice: maxPrice)
            }

            let tab = query.tab
            guard let section = nodes("//section[@class='gacha-market-section'][.//h2[normalize-space(.)='\(tab.title)']]").first else { return }
            let summary = text("normalize-space(.//*[@class='gacha-market-head']/span)", section)
            let note = text("normalize-space(//*[@class='gacha-market-note'])", nil)
            var rarities: [SelectOption] = []
            var sorts: [SelectOption] = []
            var publish: GachaMarketPublisher?
            if tab == .sale {
                guard let filter = nodes(".//form[@action='/gacha_market']", section).first else { return }
                rarities = options("rarity", filter)
                sorts = options("sort", filter)
                guard !rarities.isEmpty, !sorts.isEmpty else { return }
            } else if tab == .mine, let form = nodes("//form[@action='/gacha_market_publish' and @method='post']").first {
                guard let parsed = publisher(form) else { return }
                publish = parsed
            }
            let rowClass = tab == .sale ? "gacha-market-card" : "gacha-market-row"
            var rows: [GachaMarketRow] = []
            for row in nodes(".//*[@class='\(rowClass)']", section) {
                let icon = text(".//*[@class='gacha-title-icon']", row)
                let name = text(".//*[@class='gacha-title-name']", row)
                let label = text(".//*[@class='gacha-title-rarity']", row)
                let isUR = !nodes(".//*[contains(concat(' ',@class,' '),' gacha-title-ur ')]", row).isEmpty
                let rarity = isUR ? "UR" : label
                var serial = isUR && label != "UR" && !label.isEmpty ? "#" + label.trimmingCharacters(in: CharacterSet(charactersIn: "#")) : ""
                guard !name.isEmpty else { return }
                var fields: [(String, String)] = []
                var limit = 0
                var price = 0
                let detail: String, amount: String, caption: String, status: String
                if tab == .sale {
                    let meta = ".//*[@class='gacha-market-meta']/span"
                    detail = text("normalize-space(\(meta)[3])", row)
                    amount = text("normalize-space(\(meta)[1])", row)
                    caption = text("normalize-space(\(meta)[2])", row)
                    status = text("normalize-space(./*[3][not(self::form)])", row)
                    if let form = nodes(".//form[@action='/gacha_market_buy' and @method='post' and not(.//button[@disabled])]", row).first {
                        guard let values = hidden(form, required: ["_csrf", "listing_id"]),
                              let max = Int(text(".//input[@name='quantity']/@max", form)), max > 0,
                              let unit = Int(NativeHTML.attr(form, "data-gacha-market-price")), unit > 0 else { return }
                        fields = values
                        limit = max
                        price = unit
                        let number = NativeHTML.attr(form, "data-gacha-market-serial")
                        if !number.isEmpty { serial = number }
                    }
                } else {
                    detail = text("normalize-space(./div[1]/small)", row)
                    amount = text("normalize-space(./div[2]/text()[normalize-space(.)])", row)
                    caption = text("normalize-space(./div[2]/small)", row)
                    status = text("normalize-space(./strong)", row)
                    if tab == .mine, let form = nodes(".//form[@action='/gacha_market_cancel' and @method='post']", row).first {
                        guard let values = hidden(form, required: ["_csrf", "listing_id"]) else { return }
                        fields = values
                    }
                }
                rows.append(GachaMarketRow(icon: icon, name: name, rarity: rarity, serial: serial, detail: detail,
                                           amount: amount, caption: caption, status: status, price: price, limit: limit, hidden: fields))
            }
            let empty = text("normalize-space(.//*[@class='empty'])", section)
            guard !rows.isEmpty || !empty.isEmpty else { return }
            let pager = ".//*[@class='gacha-market-pagination']"
            let current = Int(text("normalize-space(\(pager)//li[@class='active'])", section)) ?? query.page
            var pages = Set([current])
            for link in nodes("\(pager)//a[@href]", section) {
                guard let components = URLComponents(string: NativeHTML.attr(link, "href")),
                      let value = components.queryItems?.first(where: { $0.name == "p" })?.value,
                      let page = Int(value), page > 0 else { continue }
                pages.insert(page)
            }
            result = Self(summary: summary, note: note, rows: rows, empty: empty, publisher: publish,
                          rarities: rarities, sorts: sorts, page: current, pages: pages.sorted())
        }
        guard let result else { throw ReadError.invalid }
        return result
    }
}
