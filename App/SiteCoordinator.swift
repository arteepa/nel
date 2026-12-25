import NelCore
import UIKit
import WebKit

/// Applies `NavigationPolicy` to everything a site's web view does.
@MainActor
final class SiteCoordinator: NSObject {
    private static let window: TimeInterval = 10

    private unowned let session: SiteSession
    private weak var webView: WKWebView?
    private var observations: [NSKeyValueObservation] = []

    private var limiter = RedirectLimiter()
    private var lastFallback = Date.distantPast
    private var lastTermination = Date.distantPast
    private var triedSignIn = false

    /// Last address the policy accepted. A blocked in-page route never becomes this.
    private var settledURL: URL?
    /// `WKWebView.url` already shows the target of a load that has not committed. Those loads are
    /// judged in `decidePolicyFor`, so in-page checks wait until this is false.
    private var isProvisional = false
    private var provisional: WKNavigation?

    init(session: SiteSession) {
        self.session = session
    }

    func attach(to webView: WKWebView) {
        self.webView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.url) { [weak self] _, _ in
                // One hop later, so that `didStartProvisionalNavigation` has been delivered.
                DispatchQueue.main.async { self?.checkCurrentURL() }
            },
            webView.observe(\.canGoBack) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.session.canGoBack = view.canGoBack }
            },
            webView.observe(\.estimatedProgress) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.updateProgress(view) }
            },
            webView.observe(\.isLoading) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.updateProgress(view) }
            },
        ]
    }

    private func updateProgress(_ view: WKWebView) {
        session.progress = view.isLoading ? view.estimatedProgress : 1
    }

    // MARK: - Loading

    /// A load the person asked for in the app's own interface; it starts with a clean loop count.
    func userLoad(_ url: URL) {
        limiter = RedirectLimiter()
        lastFallback = .distantPast
        triedSignIn = false
        load(URLRequest(url: url))
    }

    private func load(_ request: URLRequest) {
        guard let webView else { return }
        isProvisional = true
        provisional = nil
        provisional = session.environment.load(webView, request, replacesCurrentPage(with: request.url))
    }

    /// An ordinary load keeps the old page frozen for Back. On X that freezes its shared worker too, and
    /// the new page then waits on its splash screen for good (seen 2026-12-24). A replaced page is not kept.
    private func replacesCurrentPage(with url: URL?) -> Bool {
        guard session.site == .x else { return false }
        return [settledURL, url].allSatisfy { Site.owning(host: $0?.host() ?? "") == .x }
    }

    private func endProvisional(_ navigation: WKNavigation?) {
        guard provisional == nil || provisional === navigation else { return }
        isProvisional = false
        provisional = nil
    }

    // MARK: - Policy

    private enum Verdict {
        case allow
        case stop(then: URLRequest?)
    }

    private func verdict(for request: NavRequest) -> Verdict {
        let policy = session.nextPolicy
        switch policy.decide(request) {
        case .allow:
            return .allow
        case .cancel:
            // Also covers a blocked route tapped while already on its redirect target.
            if policy.isBlocked(request.url) { showBlockedToast(for: request.url, policy) }
            if request.isMainFrame {
                session.diagnostics.refused = Self.redacted(request.url)
                // "x-safari-https://…" asks iOS to leave for Safari. Say so rather than show a blank page.
                if request.url.scheme?.lowercased().hasPrefix("x-safari-") == true { return sentToSafari() }
            }
            return .stop(then: nil)
        case .redirect(let target):
            return redirect(request.url, to: target, policy)
        case .reloadInPlace(let url):
            return .stop(then: URLRequest(url: url))
        case .openExternally(let url):
            session.environment.openExternally(url)
            return .stop(then: nil)
        case .switchSite(let site, let url):
            session.onSwitchSite?(site, url)
            return .stop(then: nil)
        case .notice:
            session.showsSignInNotice = true
            return .stop(then: nil)
        }
    }

    /// Signed out, X sends every page except its sign-in to Safari, so offer that page once first.
    private func sentToSafari() -> Verdict {
        if let signIn = session.site.signInURL, !triedSignIn {
            triedSignIn = true
            return .stop(then: URLRequest(url: signIn))
        }
        session.failure = .sentToSafari
        return .stop(then: nil)
    }

    static func redacted(_ url: URL) -> String {
        "\(url.scheme ?? "")://\(url.host() ?? "")\(url.path())"
    }

    private func redirect(_ url: URL, to target: URL, _ policy: NavigationPolicy) -> Verdict {
        let isBlocked = policy.isBlocked(url)
        if isBlocked { showBlockedToast(for: url, policy) }
        let now = Date()
        if limiter.shouldApply(target, now: now) { return .stop(then: URLRequest(url: target)) }
        guard isBlocked else { return .allow }

        // The site keeps returning to a blocked route: try home once more, then give up visibly.
        if now.timeIntervalSince(lastFallback) >= Self.window {
            lastFallback = now
            return .stop(then: URLRequest(url: session.site.homeURL))
        }
        session.failure = .redirectLoop
        return .stop(then: nil)
    }

    /// Judges an in-page (History API) route change. Safe to call at any time.
    func checkCurrentURL() {
        guard !isProvisional, let url = webView?.url else { return }
        let policy = session.policy
        switch policy.decideSameDocument(from: settledURL, to: url) {
        case .redirect(let target):
            if case .stop(let request?) = redirect(url, to: target, policy) { load(request) }
        case .reloadInPlace(let pinned) where !session.isPaused && limiter.shouldApply(pinned, now: Date()):
            load(URLRequest(url: pinned))
        default:
            settledURL = url
        }
    }

    /// Back can restore a page whose script still has replaced filters. Loads it again, so that the script and
    /// the policy agree.
    func replaceOldPage() {
        guard session.hasOldPages, let webView else { return }
        webView.evaluateJavaScript(WebViewFactory.versionCall, in: nil, in: WebViewFactory.world) { [weak self] result in
            guard let self, case .success(let value) = result, let version = value as? Int, version > 0,
                  version != session.policy.filters.version, !isProvisional, let url = webView.url,
                  limiter.shouldApply(url, now: Date()) else { return }
            load(URLRequest(url: url))
        }
    }

    private func showBlockedToast(for url: URL, _ policy: NavigationPolicy) {
        let cls = policy.classify(url)
        let filters = policy.filters
        guard let filter = filters.routes(for: session.site).first(where: { $0.cls == cls && $0.blockedBy != nil })?.blockedBy,
              let info = filters.filters(for: session.site).first(where: { $0.id == filter }) else { return }
        session.showToast(String(localized: "toast.blocked \(info.title(for: L10n.language))"))
    }

    // MARK: - Script messages

    static func accepts(isMainFrame: Bool, scheme: String, host: String, site: Site) -> Bool {
        isMainFrame && scheme == "https" && site.appHosts.contains(host.lowercased())
    }

    private func handle(_ message: BridgeMessage) {
        switch message {
        case .ready:
            break
        case .route(_, let cls, _):
            session.diagnostics.route = cls
            // Only a prompt to look: the decision uses the web view's own address.
            checkCurrentURL()
        case .tripped(_, let reason, let rule):
            session.diagnostics.tripped = [reason, rule].compactMap { $0 }.joined(separator: " · ")
            session.tripped(emptiedPage: reason == "emptyMain")
        case .behavior(let id, let ok):
            if !ok, id.hasPrefix(FilterID.xForYou.rawValue) {
                session.showToast(String(localized: "toast.followingFailed"))
            }
        case .stats(let counts):
            session.diagnostics.stats = counts
        }
    }
}

extension SiteCoordinator: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard Self.accepts(isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host, site: session.site),
              let parsed = BridgeMessage(body: message.body) else { return }
        handle(parsed)
    }
}

// MARK: - WKNavigationDelegate

extension SiteCoordinator: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let request = navRequest(for: action) else { return decisionHandler(.cancel) }
        switch verdict(for: request) {
        case .allow where request.isMainFrame && request.isUserTap && isAuthHandoff(request.url):
            // Loading it ourselves keeps iOS from handing the tap to an installed native app.
            decisionHandler(.cancel)
            load(action.request)
        case .allow:
            decisionHandler(.allow)
        case .stop(let next):
            decisionHandler(.cancel)
            if let next {
                load(next)
            } else if request.isMainFrame {
                isProvisional = false
                provisional = nil
            }
        }
    }

    private func navRequest(for action: WKNavigationAction) -> NavRequest? {
        guard let url = action.request.url else { return nil }
        return NavRequest(url: url, isMainFrame: action.targetFrame?.isMainFrame ?? false,
                          isUserTap: action.navigationType == .linkActivated,
                          opensNewWindow: action.targetFrame == nil, currentURL: settledURL)
    }

    private func isAuthHandoff(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return session.site.authHosts.contains(host) && settledURL?.host()?.lowercased() != host
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isProvisional = true
        provisional = navigation
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        isProvisional = false
        provisional = nil
        settledURL = webView.url
        session.pageCommitted()
        replaceOldPage()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let isCurrent = provisional == nil || provisional === navigation
        endProvisional(navigation)
        let error = error as NSError
        // Cancelled by a newer load, or by this policy after a server redirect.
        let isInterruption = (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102)
        guard isCurrent, !isInterruption else { return }
        session.failure = .load(error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let now = Date()
        defer { lastTermination = now }
        isProvisional = false
        provisional = nil
        if now.timeIntervalSince(lastTermination) < Self.window {
            session.failure = .crashed
        } else {
            webView.reload()
        }
    }
}

// MARK: - WKUIDelegate

extension SiteCoordinator: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let request = navRequest(for: action) else { return nil }
        switch verdict(for: request) {
        case .allow: load(URLRequest(url: request.url))
        case .stop(let next?): load(next)
        case .stop(nil): break
        }
        return nil
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(session.site.appHosts.contains(origin.host.lowercased()) ? .prompt : .deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let reply = Reply(fallback: ()) { completionHandler() }
        let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "common.ok"), style: .default) { _ in reply.send(()) })
        present(alert)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let reply = Reply(fallback: false, completionHandler)
        let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "common.cancel"), style: .cancel) { _ in reply.send(false) })
        alert.addAction(UIAlertAction(title: String(localized: "common.ok"), style: .default) { _ in reply.send(true) })
        present(alert)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let reply = Reply(fallback: nil, completionHandler)
        let alert = UIAlertController(title: frame.securityOrigin.host, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: String(localized: "common.cancel"), style: .cancel) { _ in reply.send(nil) })
        alert.addAction(UIAlertAction(title: String(localized: "common.ok"), style: .default) { [weak alert] _ in
            reply.send(alert?.textFields?.first?.text ?? "")
        })
        present(alert)
    }

    /// Does nothing when the site is not on screen; releasing the alert then sends its fallback reply.
    private func present(_ alert: UIAlertController) {
        guard var top = webView?.window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        guard !top.isBeingDismissed, !top.isBeingPresented else { return }
        top.present(alert, animated: true)
    }
}

/// WebKit raises an exception if a dialog's completion handler is never called, so this answers
/// with the fallback when the alert goes away without a choice.
private final class Reply<Value> {
    private var completion: (@MainActor (Value) -> Void)?
    private let fallback: Value

    init(fallback: Value, _ completion: @escaping @MainActor (Value) -> Void) {
        self.fallback = fallback
        self.completion = completion
    }

    @MainActor func send(_ value: Value) {
        completion?(value)
        completion = nil
    }

    deinit {
        guard let completion else { return }
        let fallback = fallback
        DispatchQueue.main.async { completion(fallback) }
    }
}
