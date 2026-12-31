import SwiftUI
import WebKit

struct InlineReplyVerification: UIViewRepresentable {
    let session: ReplyVerification

    func makeUIView(context: Context) -> WKWebView {
        session.load()
        return session.web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: ()) {
        web.stopLoading()
        web.navigationDelegate = nil
    }
}

@MainActor @Observable final class ReplyVerification: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let topicID: Int
    let userID: Int
    private(set) var ready = false
    private(set) var failure: String?
    private var url: URL { Community.url("/topic/\(topicID)") }

    init(topicID: Int, userID: Int) {
        self.topicID = topicID
        self.userID = userID
        let config = WKWebViewConfiguration()
        config.preferences.inactiveSchedulingPolicy = .suspend
        config.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
    }

    func load() {
        ready = false
        failure = nil
        web.navigationDelegate = self
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        guard let target = action.request.url, Community.isInternal(target), target.path == url.path,
              action.request.httpMethod == "GET", action.targetFrame != nil else {
            decisionHandler(.cancel)
            if !ready { failure = "请检查登录状态后重试。" }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        ready = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { failure = "验证加载失败" }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { failure = "验证加载失败" }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        failure = "验证已中断"
    }

    private var arguments: [String: Any] { ["topicID": String(topicID), "userID": String(userID)] }

    private static let locate = """
    if (location.origin !== 'https://linux.sb' || location.pathname !== '/topic/' + topicID ||
        document.querySelector('aside .user-header-info a.user-name')?.getAttribute('href') !== '/user/' + userID) return 'account';
    const forms = [...document.querySelectorAll('form.ajax-reply-form[action="/reply_edit"]')]
        .filter(f => f.elements.namedItem('topic_id')?.value === topicID);
    const form = forms[0];
    if (forms.length !== 1 || form.querySelector('[data-jubaopen-reply], input[name="jubaopen_request_key"]')) return 'form';
    const widget = form.querySelector('.human-verification');
    const editor = form.querySelector('textarea[name="body"]:enabled');
    const button = form.querySelector('button[type="submit"],input[type="submit"]');
    if (!widget || !editor || editor.readOnly || !button) return 'form';
    """

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let layout = Self.locate + """

        const style = document.createElement('style');
        style.textContent = `
            html, body, [data-sb-verify-parent] { display:block !important; position:static !important;
                margin:0 !important; padding:0 !important; border:0 !important; background:transparent !important;
                width:100% !important; max-width:none !important; min-height:0 !important; height:auto !important;
                transform:none !important; visibility:visible !important; opacity:1 !important; }
            [data-sb-verify-parent] > :not([data-sb-verify-parent], [data-sb-verify-widget]) { display:none !important; }
            [data-sb-verify-widget] { margin:0 !important; width:100% !important; box-sizing:border-box !important; }
        `;
        widget.setAttribute('data-sb-verify-widget','');
        for (let parent = widget.parentElement; parent && parent !== document.documentElement; parent = parent.parentElement)
            parent.setAttribute('data-sb-verify-parent','');
        document.head.append(style);
        window.scrollTo(0,0);
        return widget.offsetHeight > 0 ? 'ready' : 'form';
        """
        webView.callAsyncJavaScript(layout, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            switch try? result.get() as? String {
            case "ready": self.ready = true
            case "account": self.failure = "请检查社区登录账号。"
            default: self.failure = "暂时无法显示验证，请刷新后重试。"
            }
        }
    }

    func send(_ body: String) async -> ReplyRequest.Outcome {
        guard ready, let current = web.url, Community.isInternal(current), current.path == url.path else {
            return (false, "请先加载人机验证。", false)
        }
        let script = Self.locate + """

        if (!widget.hasAttribute('data-sb-verify-widget') || form.dataset.submitting === '1' || button.disabled) return 'verify';
        if (editor.value.trim() && editor.value !== draft && editor.value !== form.sbPreviousReply) return 'conflict';
        editor.value = draft;
        form.sbPreviousReply = draft;
        editor.dispatchEvent(new Event('input', {bubbles:true}));
        let status = form.querySelector('.reply-status');
        if (!status) {
            status = document.createElement('span');
            status.className = 'reply-status';
            form.append(status);
        }
        status.textContent = '';
        return new Promise(resolve => {
            const finish = value => {
                clearTimeout(timer);
                observer.disconnect();
                document.removeEventListener('bbs1:reply-saved', saved);
                resolve(value);
            };
            const saved = event => { if (event.detail?.form === form) finish('saved'); };
            const observer = new MutationObserver(() => {
                if (form.dataset.submitting !== '1') finish(status.textContent.trim() ? 'error:' + status.textContent.trim() : 'unknown');
            });
            const timer = setTimeout(() => finish('unknown'), 30000);
            document.addEventListener('bbs1:reply-saved', saved);
            observer.observe(form, {attributes:true, attributeFilter:['data-submitting']});
            form.requestSubmit(button);
            if (form.dataset.submitting !== '1') finish('verify');
        });
        """
        var parameters = arguments
        parameters["draft"] = body
        let value: String? = await withCheckedContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: parameters, in: nil, in: .page) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
        switch value {
        case "saved": return (true, "回复已发布", false)
        case "verify": return (false, "请在下方完成人机验证后再发送。", false)
        case "account": return (false, "登录状态已变化，请重新登录。", false)
        case "conflict": return (false, "网页中已有其他草稿，请先核对。", false)
        case "form": return (false, "回复条件已变化，请重新打开回复框。", false)
        case let message? where message.hasPrefix("error:"):
            return (false, String(message.dropFirst(6)), false)
        default: return (false, "未收到回复确认，请返回话题核对后再发送。", true)
        }
    }
}
