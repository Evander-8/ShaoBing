import SwiftUI

struct GachaPoolView: View {
    let userID: Int
    @Binding var busy: Bool
    @Environment(Reader.self) private var reader
    @State private var pool: GachaPool?
    @State private var loading = false
    @State private var error: String?
    @State private var pending: GachaPool.Draw?
    @State private var drawResult: GachaPool.DrawResult?
    @State private var errorMessage: String?
    @State private var rank = "全部"

    var body: some View {
        List {
            if let pool {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("可用积分").font(.caption).foregroundStyle(.secondary)
                            Text(pool.balance).font(.title2.bold().monospacedDigit()).foregroundStyle(Color.biscuit)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("已收集").font(.caption).foregroundStyle(.secondary)
                            Text("\(pool.owned) / \(pool.total)").font(.title3.bold().monospacedDigit())
                        }
                    }.padding(.vertical, 4)
                    if !pool.draws.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 83))]) {
                            ForEach(pool.draws) { draw in
                                Button { pending = draw } label: {
                                    VStack(spacing: 4) {
                                        Text(draw.label.prefix { $0 != "(" && $0 != "（" }).font(.subheadline.bold())
                                        Text("\(draw.cost) 积分").font(.caption)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 4)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled((pool.points ?? 0) < draw.cost)
                            }
                        }
                    }
                    if !pool.news.isEmpty {
                        DisclosureGroup("近期稀有称号喜报") {
                            ForEach(pool.news.indices, id: \.self) { Text(pool.news[$0]).font(.footnote) }
                        }.font(.subheadline)
                    }
                }
                Section("抽取概率") {
                    ForEach(pool.rates) { rate in
                        HStack {
                            GachaRank(text: rate.id).frame(width: 42, alignment: .leading)
                            Text(rate.count).foregroundStyle(.secondary)
                            ProgressView(value: min(100, max(0, Double(rate.rate.replacingOccurrences(of: "%", with: "")) ?? 0)), total: 100)
                            Text(rate.rate).fontWeight(.semibold).frame(minWidth: 42, alignment: .trailing)
                        }.font(.footnote.monospacedDigit())
                    }
                }
                Section {
                    Picker("图鉴等级", selection: $rank) {
                        Text("全部").tag("全部")
                        ForEach(pool.rates) { Text($0.id).tag($0.id) }
                    }.pickerStyle(.segmented)
                } header: { Text("称号图鉴") }
                ForEach(pool.groups) { group in
                    let titles = group.titles.filter { rank == "全部" || $0.rank == rank }
                    if !titles.isEmpty {
                        Section(group.id) {
                            ForEach(titles) { title in
                                HStack(spacing: 10) {
                                    GachaBadge(icon: title.icon, rarity: title.rank)
                                    Text(title.name).font(.subheadline.weight(.medium))
                                    Spacer()
                                    GachaRank(text: title.rank)
                                }
                            }
                            if group.id.contains("需合成") {
                                NavigationLink("查看 UR 合成配方") { GachaWorkshopView(mode: .recipes) }
                            }
                        }
                    }
                }
            } else if let error {
                ContentUnavailableView { Label("称号池加载失败", systemImage: "sparkles") } description: { Text(error) } actions: {
                    Button("重新加载") { Task { await load() } }.buttonStyle(.bordered)
                }
            } else { ProgressView("正在读取称号池…").frame(maxWidth: .infinity) }
        }
        .listStyle(.insetGrouped).listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
        .disabled(loading || busy)
        .overlay { if busy { ProgressView("正在抽取…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .task { await load() }
        .refreshable { if !busy { await load() } }
        .alert("确认抽取？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { draw in
            Button(draw.label) { submit(draw) }
            Button("取消", role: .cancel) {}
        } message: { draw in Text("本次将消耗 \(draw.cost) 积分。") }
        .sheet(item: $drawResult) { result in
            GachaDrawResultSheet(result: result)
        }
        .alert("抽取结果", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    @MainActor private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            pool = try await GachaPool.load()
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription; pool = nil }
        }
    }

    @MainActor private func submit(_ draw: GachaPool.Draw) {
        guard !busy, !loading, reader.account.userID == userID else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                drawResult = try await GachaPool.draw(draw)
                await reader.refreshAccount(syncWeb: false, checkAccount: true)
            } catch {
                errorMessage = error.localizedDescription
            }
            await load()
        }
    }
}

private struct GachaDrawResultSheet: View {
    let result: GachaPool.DrawResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 6) {
                        if !result.notice.isEmpty {
                            Text(result.notice)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.biscuit)
                        }
                        Text(result.emptyCount > 0 ? "获得 \(result.wonCount) 项 · 空 \(result.emptyCount) 项" : "共获得 \(result.wonCount) 项")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if result.items.count == 1, let item = result.items.first {
                        resultCard(item, single: true)
                            .frame(maxWidth: 220)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 10) {
                            ForEach(result.items) { item in
                                resultCard(item, single: false)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.paper)
            .navigationTitle(result.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents(result.items.count <= 10 ? [.medium, .large] : [.large])
        .tint(.biscuit)
    }

    private func resultCard(_ item: GachaPool.DrawResult.Item, single: Bool) -> some View {
        VStack(spacing: single ? 8 : 5) {
            Text(item.icon.isEmpty ? "🏅" : item.icon)
                .font(single ? .largeTitle : .title2)
            Text(item.name)
                .font(single ? .headline : .caption.weight(.semibold))
                .foregroundStyle(item.isEmpty ? .secondary : .primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if item.isEmpty {
                Text("—").font(.caption2).foregroundStyle(.tertiary)
            } else {
                GachaRank(text: item.rank)
                if !item.quantity.isEmpty {
                    Text(item.quantity).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !item.detail.isEmpty {
                    Text(item.detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .padding(.vertical, single ? 22 : 12)
        .padding(.horizontal, single ? 18 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(item.isEmpty ? 0.55 : 1),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if item.isNew {
                Text("NEW")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.pink, in: Capsule())
                    .padding(6)
            }
        }
    }
}
