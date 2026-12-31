import SwiftUI
import WebKit
import Combine

struct WebReply: Identifiable {
    let id = UUID()
    let topicID: Int
    let userID: Int
    let body: String
    var url: URL { Community.url("/topic/\(topicID)#reply") }
}

struct BrowserView: View {
    let destination: Destination
    var reply: WebReply? = nil
    var onReplySaved: (() -> Void)? = nil
    @Environment(Reader.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @StateObject private var session = WebSession()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("关闭", systemImage: "xmark") { dismiss() }.frame(width: 44, height: 44)
                if session.canGoBack {
                    Button("后退", systemImage: "chevron.left") { session.web.goBack() }.frame(width: 44, height: 44)
                }
                Text(session.current?.host ?? "linux.sb").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity)
                if let post = destination.post, session.current?.path == post.url.path,
                   session.current.map(Community.isInternal) == true {
                    BookmarkButton(post: post)
                }
                Menu {
                    Button("重新加载", systemImage: "arrow.clockwise") { session.reload(destination.url) }
                    if let current = session.current, Community.isInternal(current) {
                        Button("在浏览器打开", systemImage: "safari") { openURL(current) }
                        if current.path.hasPrefix("/topic/"), let id = Int(current.lastPathComponent) {
                            ShareLink(item: Community.url("/topic/\(id)"))
                        }
                    }
                    Button("社区首页", systemImage: "house") { session.open(Community.home) }
                    if reader.account.userID != nil {
                        Button("个人设置", systemImage: "person.crop.circle") { session.open(Community.url("/profile")) }
                    } else {
                        Button("社区登录", systemImage: "person.crop.circle") { session.open(Community.url("/login")) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("更多")
            }
            .labelStyle(.iconOnly).tint(.primary).padding(.horizontal, 7)
            if let hint = session.replyHint {
                Text(hint).font(.footnote).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.biscuit.opacity(0.1))
            }
            ZStack(alignment: .top) {
                Website(session: session, initial: destination.url, reply: reply)
                if session.failed {
                    ContentUnavailableView {
                        Label("页面加载失败", systemImage: "wifi.exclamationmark")
                    } actions: {
                        Button("重新加载") { session.reload(destination.url) }.buttonStyle(.borderedProminent)
                    }.background(Color(uiColor: .systemBackground))
                } else if session.progress < 1 {
                    ProgressView(value: session.progress).progressViewStyle(.linear)
                }
            }
        }
        .alert(session.dialog?.message ?? "", isPresented: Binding(get: { session.dialog != nil }, set: { if !$0 { session.resolve(false) } })) {
            if session.dialog?.confirm == true {
                Button("取消", role: .cancel) { session.resolve(false) }
            }
            Button("确定") { session.resolve(true) }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { session.web.pauseAllMediaPlayback(completionHandler: nil) }
        }
        .onChange(of: session.loginCompleted) { _, completed in
            if completed { dismiss() }
        }
        .onChange(of: session.replySaved) { _, saved in
            guard saved, let reply, reader.account.userID == reply.userID else { return }
            onReplySaved?()
            dismiss()
        }
        .onDisappear {
            session.resolve(false)
            if session.replySaved && !session.visitedAuthentication { return }
            let checkAccount = session.visitedAuthentication
            Task { await reader.webClosed(checkAccount: checkAccount) }
        }
    }
}

private struct Website: UIViewRepresentable {
    let session: WebSession
    let initial: URL
    let reply: WebReply?
    func makeUIView(context: Context) -> WKWebView {
        session.pendingReply = reply
        session.open(initial)
        return session.web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: ()) {
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
        web.pauseAllMediaPlayback(completionHandler: nil)
    }
}

@MainActor private final class WebSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    struct Dialog {
        let message: String
        let confirm: Bool
        let answer: (Bool) -> Void
    }

    let web: WKWebView
    @Published var current: URL?
    @Published var canGoBack = false
    @Published var progress = 0.0
    @Published var failed = false
    @Published var dialog: Dialog?
    @Published private(set) var loginCompleted = false
    private(set) var visitedAuthentication = false
    private var returnAfterLogin = false
    var pendingReply: WebReply?
    @Published private(set) var replyHint: String?
    @Published private(set) var replySaved = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.inactiveSchedulingPolicy = .suspend
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = self
        web.uiDelegate = self
        web.publisher(for: \.url).receive(on: DispatchQueue.main).assign(to: &$current)
        web.publisher(for: \.canGoBack).receive(on: DispatchQueue.main).assign(to: &$canGoBack)
        web.publisher(for: \.estimatedProgress)
            .map { floor($0 * 20) / 20 }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$progress)
    }

    func open(_ url: URL) {
        returnAfterLogin = Community.isInternal(url) && url.path == "/login"
        if returnAfterLogin { visitedAuthentication = true }
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url, Community.isInternal(url) else { return }
        if url.path == "/login" { visitedAuthentication = true }
        if let reply = pendingReply {
            if url.path == reply.url.path, !visitedAuthentication {
                pendingReply = nil
                prepareReply(reply)
            }
        }
        guard returnAfterLogin else { return }
        let check = """
        location.origin === 'https://linux.sb' &&
        !!document.querySelector('.app-experience-action-grid form[action="/logout"]') &&
        !!document.querySelector('aside .user-header-info a.user-name[href^="/user/"]')
        """
        webView.evaluateJavaScript(check, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.returnAfterLogin, self.web.url == url,
                  case .success(let value) = result, value as? Bool == true else { return }
            self.loginCompleted = true
        }
    }

    private func prepareReply(_ reply: WebReply) {
        replyHint = "请核对回复内容，点击「开始验证」，通过后点「回复」。"
        let script = """
        const account = document.querySelector('aside .user-header-info a.user-name');
        if (location.origin !== 'https://linux.sb' || location.pathname !== '/topic/' + topicID ||
            account?.getAttribute('href') !== '/user/' + userID) return 'account';
        const forms = document.querySelectorAll('#reply form[action="/reply_edit"]');
        const form = forms[0];
        if (forms.length !== 1 || form.elements.namedItem('topic_id')?.value !== topicID) return 'form';
        const editor = form.querySelector('textarea[name="body"]:enabled');
        if (!editor || editor.readOnly) return 'form';
        if (editor.value.trim() && editor.value !== draft) return 'conflict';
        form.scrollIntoView({block: 'center'});
        editor.value = draft;
        editor.dispatchEvent(new Event('input', {bubbles: true}));
        return new Promise(resolve => {
            document.addEventListener('bbs1:reply-saved', event => {
                if (event.detail?.form === form) resolve('saved');
            });
        });
        """
        let arguments = ["topicID": String(reply.topicID), "userID": String(reply.userID), "draft": reply.body]
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { [weak self] result in
            guard let self, !self.visitedAuthentication, let url = self.web.url,
                  Community.isInternal(url), url.path == reply.url.path else { return }
            switch try? result.get() as? String {
            case "saved": self.replySaved = true
            case "account": self.replyHint = "请检查社区登录账号。原回复已保留在编辑器中。"
            case "conflict": self.replyHint = "网页已有另一份回复，原草稿仍在 App 编辑器中。请核对后再提交。"
            default: self.replyHint = "请核对页面中的回复状态。关闭后可返回原草稿。"
            }
        }
    }

    func reload(_ fallback: URL) {
        failed = false
        if web.reload() == nil { open(fallback) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else {
            decisionHandler(.allow)
            return
        }
        if Community.isInternal(url), ["/login", "/logout", "/oauth_login", "/register"].contains(url.path) {
            visitedAuthentication = true
            UserDefaults.standard.set(true, forKey: Community.loggedInCookieFlagKey)
        }
        let authHost = ["github.com", "accounts.google.com"].contains(url.host ?? "")
        if Community.isInternal(url) || (url.scheme == "https" && authHost) {
            if action.targetFrame == nil {
                decisionHandler(.cancel)
                webView.load(action.request)
            } else {
                decisionHandler(.allow)
            }
        } else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated && ["http", "https", "mailto"].contains(url.scheme ?? "") {
                UIApplication.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failed = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { failed = true }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { failed = true }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }

    func resolve(_ accepted: Bool) {
        let pending = dialog
        dialog = nil
        pending?.answer(accepted)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog = Dialog(message: message, confirm: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        dialog = Dialog(message: message, confirm: true, answer: completionHandler)
    }
}
