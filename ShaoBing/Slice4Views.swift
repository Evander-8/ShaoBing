import SwiftUI
import SafariServices

struct InAppSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredControlTintColor = UIColor(red: 0.96, green: 0.36, blue: 0.09, alpha: 1.0)
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct OAuthIntegrationView: View {
    @Environment(Reader.self) private var reader
    @State private var tab = 0
    @State private var info: OAuthIntegrationInfo?
    @State private var history: [OAuthHistoryItem] = []
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("应用视图", selection: $tab) {
                Text("应用接入").tag(0)
                Text("授权记录").tag(1)
                Text("应用广场").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().overlay(Color.hairline)

            if tab == 2 {
                AppsDirectoryView(embedded: true)
            } else {
                ZStack {
                    if tab == 0, let info {
                        List {
                            Section("接入名额") {
                                LabeledContent("当前配额", value: info.quotaText.isEmpty ? "—" : info.quotaText)
                                if !info.statusText.isEmpty {
                                    LabeledContent("申请状态", value: info.statusText)
                                }
                            }
                            Section("操作与文档") {
                                Button("申请接入新应用") { reader.openWeb("/forum_oauth_apps?view=apply") }
                                if let guide = info.guideURL {
                                    Button("查看完整接入指南") { reader.openExternal(guide) }
                                }
                            }
                        }
                        .listStyle(.insetGrouped)
                        .refreshable { await load() }
                    } else if tab == 1 {
                        List {
                            if history.isEmpty && !failed {
                                ContentUnavailableView("暂无授权记录", systemImage: "square.stack.3d.up")
                                    .listRowSeparator(.hidden)
                            } else {
                                ForEach(history) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.name).font(.body.weight(.semibold))
                                        if !item.detail.isEmpty {
                                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable { await load() }
                    } else if failed {
                        ContentUnavailableView {
                            Label("加载失败", systemImage: "square.stack.3d.up")
                        } actions: {
                            Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        ProgressView("正在加载…")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.surface)
        .navigationTitle("应用接入")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: tab) {
            if tab != 2 { await load() }
        }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            if tab == 0 {
                info = try await Slice4Services.loadOAuthIntegration()
            } else if tab == 1 {
                history = try await Slice4Services.loadOAuthHistory()
            }
        } catch {
            failed = true
        }
    }
}

struct InviteCodesView: View {
    @State private var status = "all"
    @State private var page: InviteCodesPage?
    @State private var quantityText = "1"
    @State private var buying = false
    @State private var confirming = false
    @State private var banner: (String, Bool)?
    @State private var copiedLegacy = false
    @State private var failed = false

    private var quantity: Int { max(1, Int(quantityText.filter(\.isNumber)) ?? 1) }

    var body: some View {
        ZStack {
            if let page {
                List {
                    if let banner {
                        Section {
                            Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(banner.1 ? .red : .green)
                        }
                    }

                    Section("购买邀请码") {
                        LabeledContent("单价", value: "\(page.unitCost) 积分 / 个")
                        TextField("购买数量", text: $quantityText).keyboardType(.numberPad)
                        Button {
                            confirming = true
                        } label: {
                            if buying { ProgressView().frame(maxWidth: .infinity) }
                            else { Text("购买 \(quantity) 个（\(quantity * page.unitCost) 积分）").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        }
                        .disabled(buying || page.csrf.isEmpty)
                    }

                    if !page.legacyLink.isEmpty {
                        Section("旧版固定邀请链接") {
                            Text(page.legacyLink).font(.caption.monospaced()).textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = page.legacyLink
                                copiedLegacy = true
                            } label: {
                                Label(copiedLegacy ? "已复制链接" : "复制链接", systemImage: copiedLegacy ? "checkmark" : "doc.on.doc")
                            }
                        }
                    }

                    Section {
                        Picker("筛选", selection: $status) {
                            Text("全部").tag("all")
                            Text("可用").tag("available")
                            Text("失效").tag("invalid")
                        }
                        .pickerStyle(.segmented)
                        .listRowSeparator(.hidden)

                        if page.codes.isEmpty {
                            Text(page.emptyText.isEmpty ? "暂无邀请码" : page.emptyText)
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ForEach(page.codes, id: \.self) { code in
                                Text(code).font(.footnote.monospaced()).textSelection(.enabled)
                            }
                        }
                    } header: {
                        Text(page.summary.isEmpty ? "我的邀请码" : "我的邀请码 · \(page.summary)")
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "key")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在加载邀请码…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("邀请码管理")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: status) { await load() }
        .alert("确认购买邀请码？", isPresented: $confirming) {
            Button("确认扣除 \((page?.unitCost ?? 1000) * quantity) 积分") { Task { await buy() } }
            Button("取消", role: .cancel) {}
        }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            page = try await Slice4Services.loadInviteCodes(status: status)
        } catch {
            failed = true
        }
    }

    @MainActor private func buy() async {
        guard let page else { return }
        buying = true
        defer { buying = false }
        let res = (try? await Slice4Services.buyInviteCodes(csrf: page.csrf, cost: page.unitCost, quantity: quantity)) ?? (false, "购买失败")
        banner = (res.1, !res.0)
        if res.0 { await load() }
    }
}
