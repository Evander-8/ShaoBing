import SwiftUI

struct GachaMarketView: View {
    @Environment(Reader.self) private var reader
    @State private var query = GachaMarketQuery()
    @State private var search = ""
    @State private var content: GachaMarketContent?
    @State private var failure: String?
    @State private var loading = false
    @State private var pending: GachaMarketRequest?
    @Binding var submitting: Bool
    @State private var feedback: String?
    @State private var showRule = false
    @State private var cachedRarities: [SelectOption] = [
        SelectOption(value: "", label: "全部等级"),
        SelectOption(value: "ur", label: "UR"),
        SelectOption(value: "ssr", label: "SSR"),
        SelectOption(value: "sr", label: "SR"),
        SelectOption(value: "r", label: "R"),
        SelectOption(value: "n", label: "N")
    ]
    @State private var cachedSorts: [SelectOption] = [
        SelectOption(value: "latest", label: "最新发布"),
        SelectOption(value: "price_asc", label: "价格从低到高"),
        SelectOption(value: "price_desc", label: "价格从高到低")
    ]
    @State private var cachedNote = ""
    @FocusState private var searching: Bool

    private var hasActiveFilter: Bool {
        !query.search.isEmpty || !query.rarity.isEmpty || query.sort != "latest"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        tabButton(.sale, "在售交易")
                        tabButton(.mine, "发布交易")
                        tabButton(.orders, "成交记录")
                    }
                    Divider()
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .disabled(submitting)
            }
            if query.tab == .sale {
                filterCard
            }
            if let content {
                if query.tab == .mine {
                    if let publisher = content.publisher, !publisher.titles.isEmpty {
                        MarketPublishSection(form: publisher, pending: $pending).id(content.id)
                    } else {
                        Section("发布交易") { Text("暂无可出售的称号").foregroundStyle(.secondary) }
                    }
                }
                Section {
                    if content.rows.isEmpty { Text(content.empty).foregroundStyle(.secondary) }
                    ForEach(content.rows) { row in
                        MarketListing(row: row, tab: query.tab, pending: $pending)
                    }
                    if content.pages.count > 1 { pagination(content) }
                } header: {
                    HStack(spacing: 6) {
                        Text(query.tab.title)
                        if query.tab == .sale, !cachedNote.isEmpty {
                            Button { showRule = true } label: {
                                Image(systemName: "info.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("交易说明")
                        }
                        Spacer()
                        Text(content.summary).font(.caption).monospacedDigit()
                    }
                }
            } else if let failure {
                Section {
                    Text(failure).foregroundStyle(.secondary)
                    Button("重新加载") { Task { await load() } }
                    if query != GachaMarketQuery(tab: query.tab) {
                        Button("重置并返回首页") { change(to: GachaMarketQuery(tab: query.tab)) }
                    }
                }
            } else {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在加载…")
                        Spacer()
                    }
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .contentMargins(.top, 4, for: .scrollContent)
        .font(.subheadline)
        .tint(.biscuit)
        .scrollDismissesKeyboard(.immediately)
        .disabled(submitting)
        .overlay {
            if submitting {
                ProgressView("正在提交…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task(id: query) { await load() }
        .refreshable { if !submitting, pending == nil { await load() } }
        .alert("交易说明", isPresented: $showRule) {
            Button("知道了", role: .cancel) {}
        } message: { Text(cachedNote) }
        .alert("确认\(pending?.verb ?? "")", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { request in
            Button("确认\(request.verb)", role: request.verb == "撤回" ? .destructive : nil) { submit(request) }
            Button("取消", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
        .alert("称号交易", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(feedback ?? "") }
    }

    private func tabButton(_ tab: GachaMarketTab, _ label: String) -> some View {
        let selected = tab == query.tab
        return Button { if !selected { change(to: GachaMarketQuery(tab: tab)) } } label: {
            VStack(spacing: 7) {
                Text(label)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.biscuit : Color.secondary)
                Capsule()
                    .fill(selected ? Color.biscuit : Color.clear)
                    .frame(width: 28, height: 2.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filterCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField("搜索称号名称", text: $search)
                            .focused($searching)
                            .submitLabel(.search)
                            .onSubmit { apply() }
                            .onChange(of: search) { _, value in if value.count > 100 { search = String(value.prefix(100)) } }
                        if !search.isEmpty {
                            Button {
                                search = ""
                                apply()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清空搜索")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button("搜索") { apply() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.biscuit, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .buttonStyle(.plain)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(cachedRarities) { option in
                            let selected = query.rarity == option.value
                            let label = option.value.isEmpty ? "全部" : option.label
                            Button {
                                if !selected { apply(rarity: option.value) }
                            } label: {
                                Text(label)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.biscuit : Color(uiColor: .tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }

                HStack(spacing: 8) {
                    Menu {
                        ForEach(cachedSorts) { option in
                            Button {
                                apply(sort: option.value)
                            } label: {
                                if query.sort == option.value {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption2)
                            Text(cachedSorts.first { $0.value == query.sort }?.label ?? "排序")
                                .font(.caption.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if hasActiveFilter {
                        Button {
                            change(to: GachaMarketQuery())
                        } label: {
                            Label("重置筛选", systemImage: "arrow.counterclockwise")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func pagination(_ page: GachaMarketContent) -> some View {
        HStack {
            Button("上一页") { jump(page.page - 1) }.disabled(!page.pages.contains(page.page - 1))
            Spacer()
            Menu("第 \(page.page) 页") {
                ForEach(page.pages, id: \.self) { number in
                    Button("第 \(number) 页") { jump(number) }.disabled(number == page.page)
                }
            }
            Spacer()
            Button("下一页") { jump(page.page + 1) }.disabled(!page.pages.contains(page.page + 1))
        }
        .buttonStyle(.borderless)
    }

    private func apply(rarity: String? = nil, sort: String? = nil) {
        change(to: GachaMarketQuery(search: search.trimmingCharacters(in: .whitespacesAndNewlines),
                                    rarity: rarity ?? query.rarity, sort: sort ?? query.sort))
    }

    private func jump(_ number: Int) {
        var next = query
        next.page = number
        change(to: next)
    }

    private func change(to next: GachaMarketQuery) {
        searching = false
        search = next.search
        if query == next { Task { await load() } }
        else { query = next; content = nil; failure = nil }
    }

    private func load() async {
        let target = query
        loading = true
        defer { if query == target { loading = false } }
        do {
            let data = try await GachaHTTP.load(target.url)
            guard !Task.isCancelled, query == target else { return }
            let parsed = try GachaMarketContent.parse(data, query: target)
            content = parsed
            if target.tab == .sale {
                if !parsed.rarities.isEmpty { cachedRarities = parsed.rarities }
                if !parsed.sorts.isEmpty { cachedSorts = parsed.sorts }
                if !parsed.note.isEmpty { cachedNote = parsed.note }
            }
            failure = nil
        } catch {
            guard !Task.isCancelled, query == target else { return }
            content = nil
            failure = error.localizedDescription
        }
    }

    private func submit(_ request: GachaMarketRequest) {
        guard !submitting, !loading else { return }
        submitting = true
        let referer = query.url
        Task {
            defer { submitting = false }
            do {
                feedback = try await GachaHTTP.submit(request.action, fields: request.fields, referer: referer)
                if request.action == "/gacha_market_publish" {
                    await reader.refreshAccount(syncWeb: false, checkAccount: true)
                }
            } catch {
                feedback = error.localizedDescription
            }
            content = nil
            await load()
        }
    }
}

private struct MarketQuantity: View {
    @Binding var quantity: Int
    let limit: Int

    var body: some View {
        HStack(spacing: 5) {
            if limit > 1 {
                TextField("数量", text: Binding(
                    get: { quantity == 0 ? "" : String(quantity) },
                    set: { quantity = Int($0) ?? 0 }
                ))
                .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center).frame(width: 55)
                .foregroundStyle((1...limit).contains(quantity) ? Color.primary : Color.red)
                .accessibilityLabel("数量，最多 \(limit) 个")
                Stepper("数量", value: Binding(get: { min(limit, max(1, quantity)) }, set: { quantity = $0 }), in: 1...limit)
                    .labelsHidden()
            } else {
                Text("1 个")
            }
        }
        .monospacedDigit()
    }
}

private struct MarketListing: View {
    let row: GachaMarketRow
    let tab: GachaMarketTab
    @Binding var pending: GachaMarketRequest?
    @State private var quantity = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                GachaBadge(icon: row.icon, rarity: row.rarity)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(row.title).fontWeight(.semibold)
                        GachaRank(text: row.rarity)
                    }
                    Text(row.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !row.status.isEmpty {
                    Text(row.status).font(.footnote.weight(.medium))
                        .foregroundStyle(row.status.hasPrefix("-") ? Color.red : Color.biscuit)
                }
            }
            if tab == .orders {
                Text(row.amount).font(.footnote)
                Text(row.caption).font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text(row.amount).fontWeight(.medium)
                    Text(row.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if tab == .mine, let cancel = row.cancellation {
                        Button("撤回", role: .destructive) { pending = cancel }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                .font(.footnote)
            }
            if tab == .sale, row.limit > 0 {
                HStack(spacing: 5) {
                    MarketQuantity(quantity: $quantity, limit: row.limit)
                    Spacer(minLength: 0)
                    let request = row.purchase(quantity)
                    if request != nil, let total = GachaMarketRequest.total(quantity, row.price) {
                        Text("合计 \(total) 积分").foregroundStyle(Color.biscuit).fontWeight(.medium)
                    } else {
                        Text("限 1–\(row.limit) 个").foregroundStyle(.red)
                    }
                    Button("购买") { pending = request }
                        .buttonStyle(.borderedProminent).controlSize(.small).disabled(request == nil)
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct MarketPublishSection: View {
    let form: GachaMarketPublisher
    @Binding var pending: GachaMarketRequest?
    @State private var titleID = ""
    @State private var instanceID: Int?
    @State private var quantity = 1
    @State private var unitPrice = "1"
    @State private var duration = ""

    private var selected: GachaMarketPublisher.Title? { form.titles.first { $0.id == titleID } }
    private var term: String { duration.isEmpty ? form.defaultDuration : duration }
    private var price: Int { Int(unitPrice) ?? 0 }

    var body: some View {
        Section {
            Picker("称号", selection: $titleID) {
                Text("请选择称号").tag("")
                ForEach(form.titles) { title in
                    Text("\(title.rarity) · \(title.name)（可出售 \(title.stock)）").tag(title.id)
                }
            }
            .onChange(of: titleID) { _, _ in
                quantity = 1
                instanceID = selected?.instances.first?.id
            }
            if let title = selected {
                if title.isUR {
                    if title.instances.isEmpty {
                        Text("没有可用的 UR 编号，请刷新库存。").font(.caption).foregroundStyle(.red)
                    } else {
                        Picker("UR 编号", selection: $instanceID) {
                            ForEach(title.instances) { item in Text("#\(item.serial)").tag(Optional(item.id)) }
                        }
                    }
                    LabeledContent("数量", value: "1 个 · 库存 \(title.stock)")
                } else if title.stock > 0 {
                    let limit = min(form.maxQuantity, title.stock)
                    HStack {
                        Text("数量 · 库存 \(title.stock)")
                        Spacer()
                        MarketQuantity(quantity: $quantity, limit: limit)
                    }
                    if !(1...limit).contains(quantity) {
                        Text("请输入 1–\(limit) 个").font(.caption).foregroundStyle(.red)
                    }
                }
                HStack {
                    Text("单价")
                    TextField("1–\(form.maxPrice)", text: $unitPrice).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    Text("积分").foregroundStyle(.secondary)
                }
                if price < 1 || price > form.maxPrice {
                    Text("请输入 1–\(form.maxPrice) 的整数单价").font(.caption).foregroundStyle(.red)
                }
                Picker("有效期", selection: Binding(get: { term }, set: { duration = $0 })) {
                    ForEach(form.durations) { Text($0.label).tag($0.value) }
                }
                HStack {
                    if let total = GachaMarketRequest.total(quantity, price), price <= form.maxPrice {
                        Text("合计 \(total) 积分").foregroundStyle(Color.biscuit).fontWeight(.medium)
                    }
                    Spacer()
                    let request = form.request(titleID: titleID, instanceID: instanceID, quantity: quantity, price: price, duration: term)
                    Button("发布交易") { pending = request }.buttonStyle(.borderedProminent).disabled(request == nil)
                }
            }
        } header: { Text("发布交易") } footer: {
            Text("单价最高 \(form.maxPrice) 积分。发布后立即托管，可随时撤回，到期退回剩余称号。")
        }
    }
}
