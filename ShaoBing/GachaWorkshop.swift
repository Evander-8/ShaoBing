import Foundation
import libxml2

enum GachaWorkshopMode {
    case forge, recycle, recipes

    var title: String {
        switch self {
        case .forge: "称号熔炼"
        case .recycle: "称号回收"
        case .recipes: "UR 称号合成"
        }
    }

    var url: URL {
        switch self {
        case .forge: Community.url("/gacha_forge_center")
        case .recycle: Community.url("/gacha_recycle_center")
        case .recipes: Community.url("/gacha_recipes")
        }
    }

    var action: String {
        switch self {
        case .forge: "/gacha_forge"
        case .recycle: "/gacha_recycle"
        case .recipes: "/gacha_recipe_craft"
        }
    }
}

struct GachaWorkshopRequest {
    let mode: GachaWorkshopMode
    let fields: [(String, String)]
    let confirmation: String

    func submit() async throws -> String {
        try await GachaHTTP.submit(mode.action, fields: fields, referer: mode.url)
    }
}

struct GachaWorkshopMaterial: Identifiable {
    let id: String
    let icon: String
    let name: String
    let rarity: String
    let detail: String
    let stock: String
    let limit: Int
    var quantity: Int
    var selected = false
}

struct GachaWorkshopGroup: Identifiable {
    let id: String
    let csrf: String
    let source: String
    let target: String
    let cost: Int
    let price: Int
    var materials: [GachaWorkshopMaterial] = []

    var isForge: Bool { cost > 0 }
    var count: Int { materials.reduce(0) { $0 + ($1.selected ? $1.quantity : 0) } }
    var batches: Int { isForge ? min(1000, count / cost) : 0 }
    var points: Int { count * price }
    var canSubmit: Bool { isForge ? batches > 0 : count > 0 }

    var request: GachaWorkshopRequest? {
        guard !csrf.isEmpty, materials.allSatisfy({ $0.quantity > 0 && $0.quantity <= $0.limit }), canSubmit else { return nil }
        var fields = [("_csrf", csrf)]
        let message: String
        if isForge {
            fields += [("source_rarity", source), ("forge_count", String(batches))]
            message = "已选 \(count) 个 \(source.uppercased())，将消耗 \(cost * batches) 个，获得 \(batches) 个 \(target) 称号。"
        } else {
            message = "回收 \(count) 个 SSR，每个 \(price) 积分，共到账 \(points) 积分。回收后不可恢复。"
        }
        for material in materials {
            if material.selected {
                fields.append((isForge ? "material_title_ids[]" : "recycle_title_ids[]", material.id))
            }
            let key = isForge ? "material_quantities[\(material.id)]" : "recycle_quantities[\(material.id)]"
            fields.append((key, String(material.quantity)))
        }
        return GachaWorkshopRequest(mode: isForge ? .forge : .recycle, fields: fields, confirmation: message)
    }
}

struct GachaWorkshopRecipe: Identifiable {
    struct Ingredient {
        let name: String
        let available: Int
        let needed: Int
        var ready: Bool { available >= needed }
    }

    let id: String
    let icon: String
    let name: String
    let title: String
    let serial: String
    let ingredients: [Ingredient]
    let button: String
    let request: GachaWorkshopRequest?
}

struct GachaWorkshopPage {
    var groups: [GachaWorkshopGroup] = []
    var recipes: [GachaWorkshopRecipe] = []
    var news: [String] = []

    static func load(_ mode: GachaWorkshopMode) async throws -> Self {
        let data = try await GachaHTTP.load(mode.url)
        return try parse(data, mode: mode)
    }

    static func parse(_ data: Data, mode: GachaWorkshopMode) throws -> Self {
        var page = Self()
        var valid = false
        NativeHTML.withXML(data) { context, text in
            func nodes(_ path: String, _ node: xmlNodePtr? = nil) -> [xmlNodePtr] {
                NativeHTML.nodes(path, in: context, on: node)
            }
            func value(_ key: String, _ form: xmlNodePtr) -> String {
                text(".//input[@type='hidden' and @name='\(key)']/@value", form)
            }
            func label(_ key: String, _ node: xmlNodePtr) -> String {
                text("normalize-space(.//*[@class='gacha-\(key)'])", node)
            }
            func number(_ string: String) -> Int? {
                guard let n = Int(string), n > 0, n <= Int(Int32.max) else { return nil }
                return n
            }
            guard let root = nodes("//div[@class='gacha-center-page']").first else { return }
            let formPath = ".//form[@action='\(mode.action)' and @method='post']"
            if mode == .recipes {
                guard let panel = nodes(".//*[@class='gacha-recipe-panel']", root).first else { return }
                for item in nodes(".//*[@class='gacha-good-news-item']", root) {
                    let line = text("normalize-space(.)", item)
                    if !line.isEmpty, !page.news.contains(line) { page.news.append(line) }
                }
                for card in nodes(".//article[contains(@class,'gacha-recipe-card')]", panel) {
                    guard let form = nodes(formPath, card).first, let button = nodes(".//button[@type='submit']", form).first else { return }
                    let id = value("recipe_id", form)
                    let csrf = value("_csrf", form)
                    let name = label("title-name", card)
                    guard number(id) != nil, !name.isEmpty, !csrf.isEmpty, !page.recipes.contains(where: { $0.id == id }) else { return }
                    var ingredients: [GachaWorkshopRecipe.Ingredient] = []
                    for span in nodes(".//*[@class='gacha-recipe-materials']/span", card) {
                        let parts = text("normalize-space(.)", span).split(separator: " ")
                        guard parts.count >= 2, let amounts = parts.last?.split(separator: "/"), amounts.count == 2,
                              let have = Int(amounts[0]), have >= 0, let need = number(String(amounts[1])) else { return }
                        ingredients.append(.init(name: parts.dropLast().joined(separator: " "), available: have, needed: need))
                    }
                    guard !ingredients.isEmpty else { return }
                    let enabled = nodes("self::button[not(@disabled)]", button).count == 1 && ingredients.allSatisfy(\.ready)
                    let confirm = NativeHTML.attr(form, "data-confirm")
                    let request = GachaWorkshopRequest(mode: mode, fields: [("_csrf", csrf), ("recipe_id", id)],
                                                       confirmation: confirm.isEmpty ? "将消耗配方材料，合成 UR「\(name)」。" : confirm)
                    page.recipes.append(.init(id: id, icon: label("title-icon", card), name: name,
                                              title: text(".//*[@class='gacha-recipe-target']/strong", card),
                                              serial: text(".//*[@class='gacha-recipe-target']//small", card),
                                              ingredients: ingredients, button: text("normalize-space(.)", button),
                                              request: enabled ? request : nil))
                }
                valid = !page.recipes.isEmpty || nodes(".//*[contains(@class,'empty')]", panel).count > 0
                return
            }

            let forge = mode == .forge
            for form in nodes(formPath, root) {
                let id = NativeHTML.attr(form, "id")
                let csrf = value("_csrf", form)
                guard !id.isEmpty, !csrf.isEmpty, !page.groups.contains(where: { $0.id == id }),
                      let button = nodes(".//button[@type='submit']", form).first else { return }
                if forge {
                    let source = value("source_rarity", form)
                    let target = NativeHTML.attr(button, "data-gacha-forge-target")
                    guard !source.isEmpty, source == NativeHTML.attr(button, "data-gacha-forge-button"),
                          !target.isEmpty, !value("forge_count", form).isEmpty,
                          let cost = number(NativeHTML.attr(button, "data-gacha-forge-cost")) else { return }
                    page.groups.append(.init(id: id, csrf: csrf, source: source, target: target, cost: cost, price: 0))
                } else {
                    guard let price = number(NativeHTML.attr(button, "data-gacha-recycle-price")) else { return }
                    page.groups.append(.init(id: id, csrf: csrf, source: "ssr", target: "", cost: 0, price: price))
                }
            }
            let prefix = forge ? "material" : "recycle"
            let limitKey = forge ? "data-gacha-forge-quantity" : "data-gacha-recycle-quantity"
            for card in nodes(".//article[contains(@class,'gacha-operation-card')]", root) {
                guard let box = nodes(".//input[@name='\(prefix)_title_ids[]' and @type='checkbox' and not(@disabled)]", card).first else { continue }
                let id = NativeHTML.attr(box, "value")
                let formID = NativeHTML.attr(box, "form")
                let name = label("title-name", card)
                let rarity = label("title-rarity", card)
                guard number(id) != nil, !name.isEmpty,
                      let index = page.groups.firstIndex(where: { $0.id == formID }),
                      rarity.lowercased() == page.groups[index].source,
                      !page.groups[index].materials.contains(where: { $0.id == id }),
                      let input = nodes(".//input[@type='number' and not(@disabled)]", card).first,
                      NativeHTML.attr(input, "form") == formID, NativeHTML.attr(input, "name") == "\(prefix)_quantities[\(id)]",
                      let stock = number(NativeHTML.attr(box, limitKey)), let maxValue = number(NativeHTML.attr(input, "max")),
                      let initial = number(NativeHTML.attr(input, "value")) else { return }
                let limit = min(stock, maxValue)
                page.groups[index].materials.append(.init(id: id, icon: label("title-icon", card), name: name, rarity: rarity,
                                                         detail: text("normalize-space(./div/p)", card), stock: text("normalize-space(./span)", card),
                                                         limit: limit, quantity: min(limit, initial)))
            }
            valid = !page.groups.isEmpty && !nodes(".//*[@class='gacha-operation-section']", root).isEmpty
        }
        guard valid else { throw URLError(.cannotParseResponse) }
        return page
    }
}
