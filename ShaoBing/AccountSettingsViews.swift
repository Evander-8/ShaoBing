import SwiftUI
import WebKit

struct CheckinView: View {
    @State private var status: CheckinStatus?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let status {
                List {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: status.checkedInToday ? "checkmark.seal.fill" : "calendar.badge.plus")
                                .font(.system(size: 46))
                                .foregroundStyle(status.checkedInToday ? .teal : Color.biscuit)
                            Text(status.checkedInToday ? "今天已签到" : "今日未签到")
                                .font(.title2.bold())
                            HStack(spacing: 24) {
                                VStack(spacing: 2) {
                                    Text(status.streakDays.isEmpty ? "—" : status.streakDays)
                                        .font(.title3.bold().monospacedDigit())
                                        .foregroundStyle(Color.biscuit)
                                    Text("连续天数").font(.caption).foregroundStyle(.secondary)
                                }
                                VStack(spacing: 2) {
                                    Text(status.totalDays.isEmpty ? "—" : status.totalDays)
                                        .font(.title3.bold().monospacedDigit())
                                    Text("累计签到").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "calendar")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在查询签到状态…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("每日签到")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        if let loaded = try? await Community.loadCheckinStatus() {
            status = loaded
        } else {
            failed = true
        }
    }
}

struct PostSignatureView: View {
    @State private var page: SignatureSettingsPage?
    @State private var signature = ""
    @State private var hideAll = false
    @State private var saving = false
    @State private var banner: (String, Bool)?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let page {
                Form {
                    if let banner {
                        Section {
                            Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(banner.1 ? .red : .green)
                        }
                    }
                    Section("签名内容（最多 80 字符、1 行）") {
                        TextField("留空可删除签名", text: $signature)
                        Text("支持 [b]、[i]、[u]；不支持 HTML、图片、引用和列表。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section {
                        Toggle("隐藏全站帖子签名", isOn: $hideAll)
                    }
                    Section {
                        Button {
                            Task { await save(page) }
                        } label: {
                            if saving { ProgressView().frame(maxWidth: .infinity) } else { Text("保存设置").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        }
                        .disabled(saving || page.csrf.isEmpty)
                    }
                }
            } else if failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "signature")
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在加载签名设置…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("我的签名")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            let loaded = try await AccountSettingsService.loadSignature()
            page = loaded
            signature = loaded.signature
            hideAll = loaded.hideAllSignatures
        } catch {
            failed = true
        }
    }

    @MainActor private func save(_ page: SignatureSettingsPage) async {
        saving = true
        defer { saving = false }
        do {
            let res = try await AccountSettingsService.saveSignature(page: page, signature: signature, hideAll: hideAll)
            banner = (res.1, !res.0)
        } catch {
            banner = (error.localizedDescription, true)
        }
    }
}

struct PrivacySettingsView: View {
    @State private var privacy: PrivacySettingsPage?
    @State private var saving = false
    @State private var banner: (String, Bool)?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let p = privacy {
                Form {
                    if let banner {
                        Section { Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(banner.1 ? .red : .green) }
                    }
                    Section("主页可见性") {
                        ForEach(p.visibilityItems.indices, id: \.self) { idx in
                            Toggle(p.visibilityItems[idx].label, isOn: Binding(
                                get: { privacy?.visibilityItems[idx].enabled ?? true },
                                set: { privacy?.visibilityItems[idx].enabled = $0 }
                            ))
                        }
                    }
                    Section("私信权限") {
                        Picker("私信隐私设置", selection: Binding(
                            get: { privacy?.directPolicy ?? "everyone" },
                            set: { v in
                                if let cur = privacy {
                                    privacy = PrivacySettingsPage(csrf: cur.csrf, visibilityItems: cur.visibilityItems, directPolicy: v, policyOptions: cur.policyOptions)
                                }
                            }
                        )) {
                            ForEach(p.policyOptions) { opt in Text(opt.label).tag(opt.value) }
                        }
                    }
                    Section {
                        Button { Task { await savePrivacy() } } label: {
                            if saving { ProgressView().frame(maxWidth: .infinity) } else { Text("保存隐私设置").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        }
                        .disabled(saving)
                    }
                }
            } else if failed {
                ContentUnavailableView { Label("加载失败", systemImage: "lock") } actions: { Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent) }
            } else {
                ProgressView("正在加载设置…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("我的隐私")
        .navigationBarTitleDisplayMode(.inline)
        .task { banner = nil; await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            privacy = try await AccountSettingsService.loadPrivacy()
        } catch {
            failed = true
        }
    }

    @MainActor private func savePrivacy() async {
        guard let p = privacy else { return }
        saving = true
        defer { saving = false }
        let res = (try? await AccountSettingsService.savePrivacy(csrf: p.csrf, items: p.visibilityItems, directPolicy: p.directPolicy)) ?? (false, "保存失败")
        banner = (res.1, !res.0)
    }
}

struct BlockListView: View {
    @State private var page: BlockSettingsPage?
    @State private var blockAI = false
    @State private var saving = false
    @State private var banner: (String, Bool)?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let page {
                Form {
                    if let banner {
                        Section { Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(banner.1 ? .red : .green) }
                    }
                    Section("AI 机器人") {
                        Toggle("屏蔽 AI 机器人", isOn: $blockAI)
                        Button {
                            Task { await save(page) }
                        } label: {
                            if saving { ProgressView().frame(maxWidth: .infinity) } else { Text("保存设置").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        }
                        .disabled(saving)
                    }
                    Section(page.quotaText.isEmpty ? "已屏蔽用户" : "已屏蔽用户（\(page.quotaText)）") {
                        if page.blockedUsers.isEmpty {
                            Text("屏蔽名单为空").foregroundStyle(.secondary)
                        } else {
                            ForEach(page.blockedUsers, id: \.self) { Text($0) }
                        }
                    }
                }
            } else if failed {
                ContentUnavailableView { Label("加载失败", systemImage: "nosign") } actions: { Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent) }
            } else {
                ProgressView("正在加载屏蔽名单…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("屏蔽名单")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            let loaded = try await AccountSettingsService.loadBlockSettings()
            page = loaded
            blockAI = loaded.blockAI
        } catch {
            failed = true
        }
    }

    @MainActor private func save(_ page: BlockSettingsPage) async {
        saving = true
        defer { saving = false }
        let res = (try? await AccountSettingsService.saveBlockAI(csrf: page.csrf, blockAI: blockAI)) ?? (false, "保存失败")
        banner = (res.1, !res.0)
    }
}

struct IdentityCenterView: View {
    @State private var page: IdentityCenterPage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let page {
                List {
                    if !page.requirements.isEmpty {
                        Section("认证条件") {
                            ForEach(page.requirements) { req in
                                HStack {
                                    Text(req.label).font(.subheadline)
                                    Spacer()
                                    Image(systemName: req.met ? "checkmark.circle.fill" : "xmark.circle")
                                        .foregroundStyle(req.met ? .teal : .secondary)
                                }
                            }
                        }
                    }
                    if !page.benefits.isEmpty {
                        Section("创作者权益") {
                            ForEach(page.benefits, id: \.self) { item in
                                Text(item).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            } else if failed {
                ContentUnavailableView { Label("加载失败", systemImage: "checkmark.seal") } actions: { Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent) }
            } else {
                ProgressView("正在加载创作认证…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("创作认证")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            page = try await AccountSettingsService.loadIdentityCenter()
        } catch {
            failed = true
        }
    }
}

struct AccountProfileSettingsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @State private var page: ProfileSettingsPage?
    @State private var bio = ""
    @State private var avatarStyle = ""
    @State private var saving = false
    @State private var banner: (String, Bool)?
    @State private var confirmingLogout = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if let page {
                Form {
                    if let banner {
                        Section { Label(banner.0, systemImage: banner.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(banner.1 ? .red : .green) }
                    }
                    Section("账号信息") {
                        LabeledContent("用户名", value: page.username.isEmpty ? "—" : page.username)
                        LabeledContent("UID", value: page.uid.isEmpty ? "—" : page.uid)
                        if !page.registeredAt.isEmpty { LabeledContent("注册时间", value: page.registeredAt) }
                        if !page.points.isEmpty { LabeledContent("积分", value: page.points) }
                    }
                    Section("个人简介") {
                        TextField("输入个人简介", text: $bio, axis: .vertical).lineLimit(2...5)
                        Button("保存简介") { Task { await saveBio(page) } }.disabled(saving || page.bioCSRF.isEmpty)
                    }
                    if !page.avatarStyleOptions.isEmpty {
                        Section("预置头像风格") {
                            Picker("风格", selection: $avatarStyle) {
                                ForEach(page.avatarStyleOptions) { opt in Text(opt.label).tag(opt.value) }
                            }
                            Button("保存预置头像") { Task { await saveStyle(page) } }.disabled(saving || page.avatarCSRF.isEmpty)
                        }
                    }
                    Section {
                        Button("安全退出登录", role: .destructive) { confirmingLogout = true }
                    }
                }
            } else if failed {
                ContentUnavailableView { Label("加载失败", systemImage: "person.crop.circle") } actions: { Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent) }
            } else {
                ProgressView("正在加载个人设置…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle("个人设置")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("确认退出当前社区账号？", isPresented: $confirmingLogout) {
            Button("确认退出", role: .destructive) { Task { await performLogout() } }
            Button("取消", role: .cancel) {}
        }
        .tint(.biscuit)
    }

    @MainActor private func load() async {
        failed = false
        do {
            let loaded = try await AccountSettingsService.loadProfileSettings()
            page = loaded
            bio = loaded.bio
            avatarStyle = loaded.avatarStyle
        } catch {
            failed = true
        }
    }

    @MainActor private func saveBio(_ page: ProfileSettingsPage) async {
        saving = true
        defer { saving = false }
        let res = (try? await AccountSettingsService.saveBio(csrf: page.bioCSRF, bio: bio)) ?? (false, "保存失败")
        banner = (res.1, !res.0)
    }

    @MainActor private func saveStyle(_ page: ProfileSettingsPage) async {
        saving = true
        defer { saving = false }
        let res = (try? await AccountSettingsService.saveAvatarStyle(csrf: page.avatarCSRF, style: avatarStyle, seed: page.avatarSeed)) ?? (false, "保存失败")
        banner = (res.1, !res.0)
    }

    @MainActor private func performLogout() async {
        guard let page else { return }
        _ = try? await AccountSettingsService.logout(csrf: page.logoutCSRF)
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        for cookie in cookies where Community.isAllowedCookieDomain(cookie.domain) {
            await store.deleteCookie(cookie)
        }
        await reader.refreshAccount(syncWeb: true, explicitLogout: true)
        dismiss()
    }
}

struct NativeDonateSheet: View {
    let topicID: Int
    let topicTitle: String

    @Environment(\.dismiss) private var dismiss
    @State private var tokens: TopicActionTokens?
    @State private var amountText = "10"
    @State private var submitting = false
    @State private var result: (String, Bool)?
    @State private var confirming = false

    private var amount: Int { Int(amountText.filter(\.isNumber)) ?? 0 }

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    Section {
                        Label(result.0, systemImage: result.1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(result.1 ? .red : .green)
                    }
                }
                Section("打赏主题") {
                    Text(topicTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    TextField("积分数量", text: $amountText).keyboardType(.numberPad)
                    HStack(spacing: 8) {
                        ForEach([5, 10, 50, 100], id: \.self) { preset in
                            Button("+\(preset)") { amountText = "\(preset)" }
                                .buttonStyle(.bordered)
                                .tint(.biscuit)
                        }
                    }
                }
                Section {
                    Button { confirming = true } label: {
                        if submitting { ProgressView().frame(maxWidth: .infinity) } else { Text("打赏 \(amount) 积分").fontWeight(.semibold).frame(maxWidth: .infinity) }
                    }
                    .disabled(submitting || amount <= 0 || (tokens?.donateCSRF.isEmpty ?? true))
                }
            }
            .navigationTitle("打赏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("关闭") { dismiss() } }
            }
            .task {
                do { tokens = try await AccountSettingsService.donationTokens(topicID: topicID) }
                catch { result = (Community.friendlyError(error), true) }
            }
            .alert("确认打赏 \(amount) 积分？", isPresented: $confirming) {
                Button("确认打赏") { Task { await submit() } }
                Button("取消", role: .cancel) {}
            }
            .tint(.biscuit)
        }
    }

    @MainActor private func submit() async {
        guard let tokens, !submitting, amount > 0 else { return }
        submitting = true
        self.tokens = nil
        defer { submitting = false }
        let res = (try? await AccountSettingsService.donate(topicID: topicID, csrf: tokens.donateCSRF, requestKey: tokens.donateRequestKey, amount: amount)) ?? (false, "未能确认打赏结果，请先核对积分记录")
        result = (res.1, !res.0)
    }
}
