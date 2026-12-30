import SwiftUI

private func rankColor(_ rank: String) -> Color {
    switch rank.uppercased() {
    case "UR": .pink
    case "SSR": .orange
    case "SR": .purple
    case "R": .blue
    case "N", "": .secondary
    default: .pink
    }
}

struct GachaBadge: View {
    let icon: String
    let rarity: String

    var body: some View {
        Group {
            if icon.isEmpty { Image(systemName: "medal.fill").foregroundStyle(rankColor(rarity)) }
            else { Text(icon) }
        }
        .font(.title2)
        .frame(width: 40, height: 40)
        .background(rankColor(rarity).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}

struct GachaRank: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            Text(text).font(.caption2.bold().monospacedDigit())
                .foregroundStyle(rankColor(text)).padding(.horizontal, 6).padding(.vertical, 3)
                .background(rankColor(text).opacity(0.11), in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
        }
    }
}

struct GachaHubView: View {
    @Environment(Reader.self) private var reader
    @State private var tab: Int
    @State private var busy = false
    @State private var collection: GachaCollection?

    init(initialTab: Int = 0) { _tab = State(initialValue: initialTab) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("称号中心", selection: $tab) {
                Text("我的称号").tag(0)
                Text("称号交易").tag(1)
                Text("称号池").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .disabled(busy)
            if let id = reader.account.userID {
                if tab == 0 {
                    HStack(spacing: 0) {
                        Button { tab = 2 } label: { tool("抽取", "sparkles", .biscuit) }
                        NavigationLink { GachaWorkshopView(mode: .forge) } label: { tool("熔炼", "flame.fill", .red) }
                        NavigationLink { GachaWorkshopView(mode: .recycle) } label: { tool("回收", "arrow.triangle.2.circlepath", .teal) }
                        NavigationLink { GachaWorkshopView(mode: .recipes) } label: { tool("UR 合成", "star.fill", .purple) }
                    }
                    .buttonStyle(.plain).disabled(busy)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    GachaInventoryView(userID: id, collection: $collection, busy: $busy)
                } else if tab == 1 {
                    GachaMarketView(submitting: $busy)
                } else {
                    GachaPoolView(userID: id, busy: $busy)
                }
            } else if reader.checkingAccount {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("请先登录社区", systemImage: "person.crop.circle", description: Text("登录后即可管理称号和交易。"))
            }
        }
        .id(reader.account.userID)
        .onChange(of: reader.account.userID) { collection = nil }
        .background(Color.paper)
        .navigationTitle("称号中心")
        .navigationBarTitleDisplayMode(.inline)
        .tint(.biscuit)
    }

    private func tool(_ name: String, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.headline).foregroundStyle(color)
                .frame(width: 40, height: 36).background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
            Text(name).font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

private struct GachaInventoryView: View {
    let userID: Int
    @Binding var collection: GachaCollection?
    @Binding var busy: Bool
    @Environment(Reader.self) private var reader
    @State private var loading = false
    @State private var error: String?
    @State private var warning: GachaChange?
    @State private var message: String?
    @State private var gifting: GachaGiftTitle?
    @State private var filter = "全部"
    @State private var selections: [String: String] = [:]

    var body: some View {
        List {
            if let page = collection, page.userID == userID {
                if let current = page.current {
                    Section {
                        titleRow(current)
                    } header: { Label("正在佩戴", systemImage: "checkmark.seal.fill").foregroundStyle(Color.biscuit) }
                }
                Section {
                    let titles = page.titles.filter { !$0.equipped && (filter == "全部" || $0.rarity == filter || (filter == "已锁定" && $0.locked)) }
                    if titles.isEmpty { Text("没有其他符合条件的称号").font(.subheadline).foregroundStyle(.secondary) }
                    ForEach(titles) { item in titleRow(item) }
                } header: {
                    HStack {
                        Text("共 \(page.titles.count) 种称号")
                        Spacer()
                        Menu {
                            Picker("筛选", selection: $filter) {
                                ForEach(["全部", "UR", "SSR", "SR", "R", "N", "已锁定"], id: \.self) { Text($0).tag($0) }
                            }
                        } label: { Label(filter, systemImage: "line.3.horizontal.decrease.circle") }
                    }
                } footer: {
                    Text("锁定会保护该称号的全部库存和编号。解锁后才可用于熔炼、回收、赠送、交易或合成。")
                }
            } else if let error {
                ContentUnavailableView { Label("称号加载失败", systemImage: "medal") } description: { Text(error) } actions: {
                    Button("重新加载") { Task { await refresh() } }.buttonStyle(.bordered)
                }
            } else { ProgressView("正在读取称号…").frame(maxWidth: .infinity) }
        }
        .listStyle(.insetGrouped).listSectionSpacing(.compact)
        .contentMargins(.top, 6, for: .scrollContent)
        .disabled(busy || loading)
        .overlay { if busy { ProgressView("正在核对称号…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .task { await refresh() }
        .refreshable { await refresh() }
        .alert("确认更改 UR 佩戴权益？", isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } }), presenting: warning) { change in
            Button(change.label, role: .destructive) { apply(change, confirmed: true) }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("切换编号、改戴其他称号或卸下 UR 会取消佩戴权益。正在进行的聚宝盆活动将失去收益。") }
        .alert("称号管理", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(message ?? "") }
        .sheet(item: $gifting) { title in
            GachaGiftView(title: title, userID: userID) {
                Task {
                    await FeedCache.shared.clear()
                    await refresh()
                }
            }
        }
    }

    private func titleRow(_ item: GachaTitle) -> some View {
        let instance = selections[item.id] ?? (item.instance.isEmpty ? item.options.first?.value ?? "" : item.instance)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GachaBadge(icon: item.icon, rarity: item.rarity)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.headline)
                        GachaRank(text: item.rarity)
                        if !item.serial.isEmpty { GachaRank(text: item.serial) }
                        if item.locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                    }
                    if !item.detail.isEmpty { Text(item.detail).font(.subheadline).foregroundStyle(.secondary) }
                    Text(item.meta).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                if !item.options.isEmpty {
                    Picker("编号", selection: Binding(get: { instance }, set: { selections[item.id] = $0 })) {
                        ForEach(item.options) { Text($0.label).tag($0.value) }
                    }.labelsHidden().pickerStyle(.menu).fixedSize()
                }
                if !item.equip.isEmpty && (!item.equipped || instance != item.instance) {
                    Button(item.equipped ? "切换" : "佩戴") { apply(.equip(item, instance)) }.buttonStyle(.borderedProminent)
                }
                if item.equipped && !item.unequip.isEmpty {
                    Button("卸下") { apply(.unequip(item)) }.buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
                Menu {
                    if !item.lock.isEmpty {
                        Button(item.locked ? "解锁" : "锁定", systemImage: item.locked ? "lock.open" : "lock") { apply(.lock(item)) }
                    }
                    if let gift = item.gift, !item.locked {
                        Button("赠送", systemImage: "gift") { gifting = gift }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 36) }
                .buttonStyle(.borderless).accessibilityLabel("管理\(item.name)")
            }
            .controlSize(.small)
        }.padding(.vertical, 4)
    }

    @MainActor private func update(_ page: GachaCollection) {
        guard case let .signedIn(profile) = reader.account, profile.id == userID else { return }
        collection = page
        selections = [:]
        let current = page.current
        let badge = current.flatMap { $0.serial.isEmpty ? $0.rarity : String($0.serial.dropFirst()) } ?? ""
        reader.acceptAccount(.signedIn(AccountProfile(id: profile.id, name: profile.name, avatar: profile.avatar,
            group: profile.group, title: current?.name ?? "", serial: badge, stats: profile.stats)))
    }

    @MainActor private func refresh() async {
        guard !loading, !busy else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await GachaCollection.load(userID: userID)
            try Task.checkCancellation()
            update(page)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription; collection = nil }
        }
    }

    @MainActor private func apply(_ change: GachaChange, confirmed: Bool = false) {
        guard !busy, !loading, let page = collection, reader.account.userID == userID else { return }
        if !confirmed && change.needsConfirmation(page) { warning = change; return }
        busy = true
        Task {
            defer { busy = false }
            var issue: String?
            do {
                _ = try await GachaHTTP.submit(change.action, fields: change.fields(confirmed: confirmed), referer: Community.url("/gacha_profile"))
            } catch { issue = error.localizedDescription }
            do {
                let fresh = try await GachaCollection.load(userID: userID)
                guard reader.account.userID == userID else { return }
                update(fresh)
                if !change.verified(in: fresh) { message = issue ?? "服务器尚未确认\(change.label)，请稍后刷新。" }
            } catch {
                collection = nil
                self.error = error.localizedDescription
                message = issue ?? GachaHTTP.uncertain
            }
        }
    }
}
