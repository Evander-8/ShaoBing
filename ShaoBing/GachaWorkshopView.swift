import SwiftUI

struct GachaWorkshopView: View {
    let mode: GachaWorkshopMode

    @State private var page = GachaWorkshopPage()
    @State private var selectedGroup = ""
    @State private var loading = false
    @State private var submitting = false
    @State private var failure: String?
    @State private var pending: GachaWorkshopRequest?
    @State private var result: String?

    private var group: GachaWorkshopGroup? {
        page.groups.first { $0.id == selectedGroup }
    }

    var body: some View {
        List {
            if let failure {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure)
                } actions: {
                    Button("重新加载") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
            } else if page.groups.isEmpty && page.recipes.isEmpty && loading {
                ProgressView("正在加载…").frame(maxWidth: .infinity)
            } else if mode == .recipes {
                recipes
            } else if let group {
                materials(group)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let group, failure == nil { actionBar(group) }
        }
        .tint(.biscuit)
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(loading || submitting)
        .overlay { if submitting { ProgressView("正在提交…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .task { await load() }
        .refreshable { await load() }
        .alert("确认\(mode.title)？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { request in
            Button("确认\(mode.title)", role: .destructive) {
                guard !submitting, !loading else { return }
                submitting = true
                Task { await submit(request) }
            }
            Button("取消", role: .cancel) {}
        } message: { request in
            Text(request.confirmation)
        }
        .alert(mode.title, isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(result ?? "")
        }
    }

    @ViewBuilder
    private func materials(_ group: GachaWorkshopGroup) -> some View {
        Section {
            if mode == .forge {
                Picker("熔炼等级", selection: $selectedGroup) {
                    ForEach(page.groups) { item in
                        Text("\(item.source.uppercased()) × \(item.cost) → \(item.target)").tag(item.id)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                LabeledContent("今日回收价", value: "\(group.price) 积分 / 个").font(.subheadline.weight(.medium))
            }
        } footer: {
            Text(mode == .forge ? "只消耗勾选的称号，每次最多熔炼 1000 组。已佩戴称号保留 1 个。" : "每日回收数量不限，已佩戴称号保留 1 个。回收后不可恢复。")
        }
        Section {
            if group.materials.isEmpty {
                Text("暂无可用的 \(group.source.uppercased()) 称号").foregroundStyle(.secondary)
            }
            ForEach($page.groups) { $item in
                if item.id == selectedGroup {
                    ForEach($item.materials) { $material in
                        WorkshopMaterialRow(material: $material)
                    }
                }
            }
        } header: {
            Text(mode == .forge ? "选择熔炼材料" : "选择回收称号")
        }
    }

    private func actionBar(_ group: GachaWorkshopGroup) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选 \(group.count) 个 \(group.source.uppercased())").font(.subheadline.weight(.medium))
                if group.isForge {
                    Text("消耗 \(group.cost * group.batches) 个 · 获得 \(group.batches) 个 \(group.target)")
                } else {
                    Text("共到账 \(group.points) 积分")
                }
            }
            .font(.caption)
            .monospacedDigit()
            Spacer()
            Button(group.isForge ? "熔炼 \(group.batches) 次" : "回收所选") { pending = group.request }
                .buttonStyle(.borderedProminent)
                .disabled(!group.canSubmit)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var recipes: some View {
        Section {
            if !page.news.isEmpty {
                DisclosureGroup("合成喜报") {
                    ForEach(page.news, id: \.self) { Text($0).font(.footnote) }
                }
            }
            Text("按配方消耗指定称号，已佩戴称号保留 1 个。材料数量显示为可用 / 所需。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if page.recipes.isEmpty { Text("暂无合成配方").foregroundStyle(.secondary) }
        ForEach(page.recipes) { recipe in
            Section {
                HStack {
                    GachaBadge(icon: recipe.icon, rarity: "UR")
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(recipe.name).font(.subheadline.weight(.semibold))
                            GachaRank(text: "UR")
                        }
                        Text([recipe.title, recipe.serial].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 14)], spacing: 8) {
                    ForEach(recipe.ingredients.indices, id: \.self) { index in
                        let item = recipe.ingredients[index]
                        HStack(spacing: 4) {
                            Image(systemName: item.ready ? "checkmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(item.ready ? Color.biscuit : .secondary)
                            Text(item.name)
                            Spacer(minLength: 0)
                            Text("\(item.available)/\(item.needed)").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
                Button { pending = recipe.request } label: {
                    Text(recipe.button).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                }
                .disabled(recipe.request == nil)
            }
        }
    }

    @MainActor
    private func load() async {
        guard !loading, !submitting, pending == nil else { return }
        await reload()
    }

    @MainActor
    private func reload() async {
        loading = true
        failure = nil
        defer { loading = false }
        do {
            page = try await GachaWorkshopPage.load(mode)
            if group == nil {
                selectedGroup = page.groups.first(where: { !$0.materials.isEmpty })?.id ?? page.groups.first?.id ?? ""
            }
        } catch {
            page = GachaWorkshopPage()
            failure = error.localizedDescription
        }
    }

    @MainActor
    private func submit(_ request: GachaWorkshopRequest) async {
        let message: String
        do {
            message = try await request.submit()
        } catch {
            message = error.localizedDescription
        }
        await reload()
        submitting = false
        result = message
    }
}

private struct WorkshopMaterialRow: View {
    @Binding var material: GachaWorkshopMaterial
    @State private var editing = false
    @State private var draft = ""

    private var validQuantity: Int? {
        guard let value = Int(draft), (1...material.limit).contains(value) else { return nil }
        return value
    }

    var body: some View {
        VStack(spacing: 8) {
            Button { material.selected.toggle() } label: {
                HStack {
                    GachaBadge(icon: material.icon, rarity: material.rarity)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(material.name).font(.subheadline.weight(.medium))
                            GachaRank(text: material.rarity)
                        }
                        if !material.detail.isEmpty { Text(material.detail).font(.caption).foregroundStyle(.secondary) }
                        Text(material.stock).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: material.selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(material.selected ? Color.biscuit : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(material.selected ? .isSelected : [])
            if material.selected && material.limit > 1 {
                HStack {
                    Button("数量 \(material.quantity)") {
                        draft = String(material.quantity)
                        editing = true
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline.monospacedDigit())
                    Spacer()
                    Stepper("数量", value: $material.quantity, in: 1...material.limit).labelsHidden()
                }
                .padding(.leading, 48)
            }
        }
        .alert("设置数量", isPresented: $editing) {
            TextField("数量", text: $draft).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("确定") { if let validQuantity { material.quantity = validQuantity } }
                .disabled(validQuantity == nil)
        } message: {
            Text("请输入 1 至 \(material.limit) 的整数")
        }
    }
}
