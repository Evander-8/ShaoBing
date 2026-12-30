import SwiftUI

struct OrdersView: View {
    @Environment(Reader.self) private var reader
    @State private var side: OrderSide = .buy
    @State private var type: OrderTypeFilter = .all
    @State private var page: OrdersPage?
    @State private var loading = false
    @State private var failed = false
    @State private var revealedCodes: Set<String> = []
    @State private var copiedOrderID: String?
    @State private var refundTarget: OrderItem?
    @State private var refundReason = ""
    @State private var refunding = false
    @State private var refundBanner: (String, Bool)?

    private var currentPath: String {
        OrderSide.path(side: side, type: type)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("交易方向", selection: $side) {
                ForEach(OrderSide.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            HStack(spacing: 8) {
                ForEach(OrderTypeFilter.allCases) { item in
                    let active = type == item
                    Button {
                        type = item
                    } label: {
                        Text(item.title)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? Color.biscuit : Color.pillTrack, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            List {
                if let page {
                    if page.items.isEmpty {
                        ContentUnavailableView(
                            page.emptyText.isEmpty ? "暂无订单记录" : page.emptyText,
                            systemImage: "list.clipboard"
                        )
                        .listRowSeparator(.hidden)
                    } else {
                        ForEach(page.items) { order in
                            orderCard(order)
                        }
                        if let next = page.next {
                            Button("加载下一页") {
                                Task { await load(pageURL: next) }
                            }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(Color.biscuit)
                        }
                    }
                } else if failed {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "list.clipboard")
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                    .listRowSeparator(.hidden)
                } else if loading {
                    ProgressView("正在加载订单…")
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
        }
        .background(Color.surface)
        .navigationTitle("我的订单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("打开站内页面", systemImage: "safari") {
                    reader.openWeb(currentPath)
                }
            }
        }
        .task(id: "\(side.rawValue)-\(type.rawValue)") {
            page = nil
            revealedCodes.removeAll()
            copiedOrderID = nil
            await load()
        }
        .sheet(item: $refundTarget) { target in
            NavigationStack {
                Form {
                    Section("退款订单") {
                        Text(target.title).font(.subheadline.weight(.semibold))
                        if !target.price.isEmpty { LabeledContent("金额", value: target.price) }
                        TextField("退款原因（可选）", text: $refundReason)
                    }
                    Section {
                        Button(role: .destructive) {
                            Task { await performRefund(target) }
                        } label: {
                            if refunding { ProgressView().frame(maxWidth: .infinity) }
                            else { Text(target.refundLabel).fontWeight(.semibold).frame(maxWidth: .infinity) }
                        }
                        .disabled(refunding || target.refundCSRF.isEmpty || target.orderID.isEmpty)
                    }
                }
                .navigationTitle("订单退款")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("取消") { refundTarget = nil } }
                }
            }
            .presentationDetents([.medium])
            .tint(.biscuit)
        }
        .alert(refundBanner?.0 ?? "", isPresented: Binding(get: { refundBanner != nil }, set: { if !$0 { refundBanner = nil } })) {
            Button("确定") { refundBanner = nil }
        }
        .tint(.biscuit)
    }

    @MainActor private func performRefund(_ target: OrderItem) async {
        refunding = true
        defer { refunding = false }
        let res = (try? await Slice4Services.refundOrder(
            actionPath: target.refundActionPath,
            csrf: target.refundCSRF,
            kind: target.orderKind,
            orderID: target.orderID,
            reason: refundReason
        )) ?? (false, "退款失败")
        refundTarget = nil
        refundBanner = (res.1, !res.0)
        if res.0 { await load() }
    }

    private func orderCard(_ order: OrderItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(order.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                if !order.price.isEmpty {
                    Text(order.price)
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.biscuit)
                        .layoutPriority(1)
                }
            }

            if !order.topicTitle.isEmpty {
                if let url = order.topicURL, Community.isInternal(url),
                   url.path.hasPrefix("/topic/"), let id = Int(url.path.dropFirst(7)) {
                    NavigationLink(value: Route.topic(Post(id: id, title: order.topicTitle, author: "", forum: ""))) {
                        Text(order.topicTitle)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(order.topicTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if !order.meta.isEmpty {
                Text(order.meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if !order.settlement.isEmpty {
                Text(order.settlement)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            if !order.secretCode.isEmpty {
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { revealedCodes.contains(order.id) },
                        set: { expanded in
                            if expanded {
                                revealedCodes.insert(order.id)
                            } else {
                                revealedCodes.remove(order.id)
                            }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(order.secretCode)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 8))
                        Button {
                            UIPasteboard.general.string = order.secretCode
                            copiedOrderID = order.id
                        } label: {
                            Label(copiedOrderID == order.id ? "已复制卡密" : "复制卡密",
                                  systemImage: copiedOrderID == order.id ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.biscuit)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.top, 4)
                } label: {
                    Text("查看卡密")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.biscuit)
                }
            }

            if !order.refundLabel.isEmpty {
                Button {
                    refundTarget = order
                    refundReason = ""
                } label: {
                    Label(order.refundLabel, systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    @MainActor private func load(pageURL: URL? = nil) async {
        guard !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let loaded = try await CommunityServices.loadOrders(side: side, type: type, pageURL: pageURL)
            try Task.checkCancellation()
            if pageURL == nil {
                page = loaded
            } else if let current = page {
                let ids = Set(current.items.map(\.id))
                let merged = current.items + loaded.items.filter { !ids.contains($0.id) }
                page = OrdersPage(items: merged, emptyText: loaded.emptyText, next: loaded.next)
            } else {
                page = loaded
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
