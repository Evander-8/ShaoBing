import SwiftUI
import WebKit
import Combine

struct GachaGiftView: View {
    let title: GachaGiftTitle
    let userID: Int
    let onSent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var instanceID: Int
    @State private var query = ""
    @State private var reviewing = false

    init(title: GachaGiftTitle, userID: Int, onSent: @escaping () -> Void) {
        self.title = title
        self.userID = userID
        self.onSent = onSent
        _instanceID = State(initialValue: title.instances.first?.id ?? 0)
    }

    var body: some View {
        let recipient = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUR = title.rarity == "ur"
        let instance = isUR ? title.instances.first { $0.id == instanceID } : nil
        NavigationStack {
            Form {
                Section("赠送 1 个称号") {
                    LabeledContent(title.rarity.uppercased(), value: title.name)
                    if isUR {
                        if title.instances.isEmpty {
                            Text("暂无可赠送的编号").foregroundStyle(.secondary)
                        } else {
                            Picker("赠送编号", selection: $instanceID) {
                                ForEach(title.instances) { Text("#\($0.serial)").tag($0.id) }
                            }
                        }
                        Label("赠出佩戴中的 UR 可能取消佩戴权益，并失去进行中聚宝盆的收益。", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                Section {
                    TextField("用户名或 UID", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if recipient.count > 40 { Text("最多输入 40 个字符").foregroundStyle(.red) }
                } header: {
                    Text("接收用户")
                } footer: {
                    Text("每天只能向同一用户赠送 1 个称号，北京时间零点重置。")
                }
                Button("预览接收用户") { reviewing = true }
                    .disabled(recipient.isEmpty || recipient.count > 40 || (isUR && instance == nil))
            }
            .navigationTitle("赠送称号").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .navigationDestination(isPresented: $reviewing) {
                GiftReview(title: title, instance: instance, query: recipient, userID: userID,
                           onSent: onSent, close: { dismiss() })
            }
        }
    }
}

private struct GiftReview: View {
    let title: GachaGiftTitle
    let instance: GachaGiftTitle.Instance?
    let query: String
    let userID: Int
    let onSent: () -> Void
    let close: () -> Void
    @StateObject private var session = GiftSession()
    @State private var confirm = false

    var body: some View {
        let gift = title.name + (instance.map { " #\($0.serial)" } ?? "")
        VStack(spacing: 16) {
            LabeledContent("赠送称号", value: gift)
            if let user = session.recipient {
                LabeledContent("接收用户", value: user)
            }
            if session.phase == .finished || session.phase == .failed {
                Text(session.message).frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
                Button("完成", action: close).buttonStyle(.borderedProminent)
            } else {
                if session.phase == .loading {
                    ProgressView("正在查询接收用户…")
                } else if session.phase == .posting {
                    ProgressView("正在赠送…")
                } else {
                    Text(session.message.isEmpty ? "请手动完成下方的站点验证" : session.message)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                GiftVerification(web: session.web)
                    .opacity(session.phase == .loading || session.phase == .posting ? 0 : 1)
                    .allowsHitTesting(session.phase == .ready || session.phase == .confirming)
                Button("确认赠送") { confirm = true }.buttonStyle(.borderedProminent)
                    .disabled(session.phase != .ready)
                    .alert("确认将「\(gift)」赠送给 \(session.recipient ?? "")？", isPresented: $confirm) {
                        Button("确认赠送", role: .destructive) { session.submit() }
                        Button("取消", role: .cancel) {}
                    } message: {
                        if title.rarity == "ur" {
                            Text("提交后仍需在站点弹窗中完成 UR 佩戴权益确认。")
                        }
                    }
            }
        }
        .padding()
        .navigationTitle("核对赠送信息").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(session.busy || session.phase == .finished)
        .interactiveDismissDisabled(session.busy)
        .alert("linux.sb", isPresented: Binding(get: { session.dialog != nil }, set: { if !$0 { session.resolve(false) } })) {
            if session.dialog?.confirm == true { Button("取消", role: .cancel) { session.resolve(false) } }
            Button("确定") { session.resolve(true) }
        } message: { Text(session.dialog?.message ?? "") }
        .onAppear { session.start(title, instance, query, userID) }
        .onChange(of: session.sent) { _, sent in if sent { onSent() } }
        .onDisappear { session.stop() }
    }
}

private struct GiftVerification: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor private final class GiftSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Phase { case loading, ready, confirming, posting, finished, failed }
    struct Dialog {
        let message: String
        let confirm: Bool
        let answer: (Bool) -> Void
    }

    let web = WKWebView()
    @Published private(set) var phase = Phase.loading
    @Published private(set) var recipient: String?
    @Published private(set) var message = ""
    @Published private(set) var sent = false
    @Published private(set) var dialog: Dialog?
    var busy: Bool { phase == .confirming || phase == .posting }
    private var expected: [String: Any] = [:]
    private let unknown = "无法确认赠送结果，请先核对称号记录，避免重复赠送。"

    func start(_ title: GachaGiftTitle, _ instance: GachaGiftTitle.Instance?, _ query: String, _ userID: Int) {
        guard expected.isEmpty else { return }
        expected = ["titleID": title.id, "name": title.name, "rarity": title.rarity, "owner": userID,
                    "instanceID": instance?.id ?? 0, "serial": instance?.serial ?? "", "query": query]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.load(URLRequest(url: Community.url("/gacha_profile"), cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func stop() {
        resolve(false)
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
    }

    func submit() {
        guard phase == .ready, recipient != nil else { return }
        phase = .confirming
        message = "请按站点提示完成确认。"
        runForm()
    }

    private func runForm() {
        let stage = phase
        web.callAsyncJavaScript(Self.form, arguments: ["expected": expected], in: nil, in: .page) { [weak self] result in
            guard let self, self.phase == stage else { return }
            guard case .success(let value) = result, let info = value as? [String: String] else {
                self.finish(stage == .loading ? "无法读取赠送信息，请检查登录状态后重试。" : self.unknown)
                return
            }
            if let error = info["error"] { self.finish(error); return }
            if stage == .loading {
                guard let name = info["username"], !name.isEmpty, let id = info["id"], let uid = Int(id), uid > 0 else {
                    self.finish("无法确认接收用户，请返回重试。")
                    return
                }
                self.expected["id"] = id
                self.expected["username"] = name
                self.recipient = "\(name)（UID \(id)）"
            }
            self.message = info["tip"] ?? ""
            self.phase = .ready
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url, Community.isInternal(url),
              action.navigationType != .linkActivated else { decisionHandler(.cancel); return }
        if phase == .confirming, action.request.httpMethod == "POST", url == Community.url("/gacha_gift") {
            phase = .posting
            decisionHandler(.allow)
        } else if action.request.httpMethod == "GET", (phase == .loading && url.path == "/gacha_profile") || phase == .posting {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if phase == .loading { finish("无法打开赠送页面，请检查登录状态。") }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = web.url, Community.isInternal(url) else { failed(); return }
        if phase == .loading {
            runForm()
        } else if phase == .posting {
            web.evaluateJavaScript("location.origin === 'https://linux.sb' && window.__pageFlash") { [weak self] value, _ in
                guard let self, self.phase == .posting else { return }
                let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                self.sent = Self.isSuccess(text)
                self.finish(text.isEmpty ? self.unknown : text)
            }
        }
    }

    private static func isSuccess(_ text: String) -> Bool {
        guard !["失败", "错误", "未成功", "未能", "没有", "无法", "上限", "每天", "今日已", "今天已", "重复"].contains(where: text.contains) else { return false }
        return text.contains("赠送成功") || text.contains("成功赠送") || text.hasPrefix("已赠送给") ||
            (text.hasPrefix("已将") && text.contains("赠送给"))
    }

    private func finish(_ text: String) {
        guard phase != .finished, phase != .failed else { return }
        message = text
        phase = phase == .loading ? .failed : .finished
    }

    private func failed() { finish(busy ? unknown : "加载失败，请检查网络后重新打开。") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }

    func resolve(_ answer: Bool) {
        let pending = dialog
        dialog = nil
        pending?.answer(answer)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame, frame.request.url.map(Community.isInternal) == true else { completionHandler(false); return }
        dialog = Dialog(message: message, confirm: true, answer: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard frame.isMainFrame, frame.request.url.map(Community.isInternal) == true else { completionHandler(); return }
        dialog = Dialog(message: message, confirm: false) { _ in completionHandler() }
    }

    private static let form = #"""
    const stale = {error:'赠送信息已变化，请刷新称号列表后重试。'};
    if (location.origin !== 'https://linux.sb' || location.pathname !== '/gacha_profile') return stale;
    const owner = document.querySelector('aside .user-header-info a.user-name[href^="/user/"]');
    const form = document.querySelector('#gachaGiftModal form[action="/gacha_gift"]');
    if (owner?.pathname !== '/user/' + expected.owner || !form || form.method !== 'post' ||
        form.action !== location.origin + '/gacha_gift' || form.dataset.gachaRecipientUrl !== '/gacha_gift_recipient_preview' ||
        !form.querySelector('.human-verification')) return stale;
    const fields = form.elements, input = fields.recipient, instance = fields.instance_id;
    const submit = form.querySelector('#gachaGiftSubmit');
    const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
    if (!expected.id) {
        let gift;
        for (const button of document.querySelectorAll('.gacha-gift-btn:not(:disabled)')) {
            const args = button.getAttribute('onclick')?.match(/^gachaGiftModalOpen\((.*)\);?$/);
            if (!args) continue;
            const data = JSON.parse(args[1]);
            if (data.id === expected.titleID && data.name === expected.name && data.rarity === expected.rarity) {
                gift = data;
                break;
            }
        }
        if (!gift) return stale;
        const style = document.createElement('style');
        style.textContent = `body > :not(:has(#gachaGiftModal),#gachaGiftModal,#notify-modal,#toast),
            body :has(#gachaGiftModal) > :not(:has(#gachaGiftModal),#gachaGiftModal),
            #gachaGiftModal .modal-head, #gachaGiftModal form > :not(.human-verification) { display:none!important }
            body :has(#gachaGiftModal) { display:contents!important }
            #gachaGiftModal, #gachaGiftModal .modal-panel, #gachaGiftModal .modal-body { padding:0!important; width:100%!important; background:transparent!important; box-shadow:none!important }
            #notify-modal, #toast { z-index:2147483647!important }`;
        document.head.append(style);
        gachaGiftModalOpen(gift);
        input.blur();
        if (gift.rarity === 'ur') instance.value = String(expected.instanceID);
        input.value = expected.query;
        input.dispatchEvent(new Event('input', {bubbles:true}));
        const tip = form.querySelector('[data-gacha-gift-recipient-tip]');
        const original = tip.textContent;
        for (let i = 0; i < 120 && !form.dataset.gachaRecipientResolved; i++) {
            await wait(100);
            if (!form.dataset.gachaRecipientResolved && tip.textContent !== original && !tip.textContent.includes('正在查询'))
                return {error:tip.textContent};
        }
        if (!form.dataset.gachaRecipientResolved) return {error:'查询超时，请稍后重试。'};
    }
    const id = fields.recipient_id.value;
    const username = form.querySelector('[data-gacha-gift-recipient-name]').textContent;
    if (fields.title_id.value !== String(expected.titleID) || input.value !== expected.query ||
        !username || !(Number(id) > 0) || form.dataset.gachaRecipientResolved !== id || submit.disabled ||
        form.querySelector('[data-gacha-gift-recipient-preview]').hidden ||
        form.querySelector('[data-gacha-gift-recipient-uid]').textContent !== 'UID: ' + id ||
        (expected.rarity === 'ur' ? instance.disabled || instance.value !== String(expected.instanceID) ||
        instance.selectedOptions[0]?.textContent !== '#' + expected.serial : !instance.disabled)) return stale;
    if (Number(id) === expected.owner) return {error:'不能向自己赠送称号。'};
    if (!expected.id) return {id,username};
    if (id !== expected.id || username !== expected.username) return stale;
    let lastSubmit;
    const observe = event => {
        if (event.target !== form) return;
        lastSubmit = event;
        if (fields.recipient_id.value !== id || form.dataset.gachaRecipientResolved !== id ||
            input.value !== expected.query || fields.title_id.value !== String(expected.titleID) ||
            (expected.rarity === 'ur' && instance.value !== String(expected.instanceID))) event.preventDefault();
    };
    window.addEventListener('submit', observe, true);
    try {
        form.requestSubmit(submit);
        while (document.querySelector('#notify-modal:not([hidden])')) await wait(150);
    } finally {
        window.removeEventListener('submit', observe, true);
    }
    if (lastSubmit && !lastSubmit.defaultPrevented) {
        await wait(12000);
        return {error:'无法确认赠送结果，请先核对称号记录，避免重复赠送。'};
    }
    return {tip:'尚未提交，请确认已完成站点验证和权益确认。'};
    """#
}
