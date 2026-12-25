import Observation
import SieveCore
import UIKit
import WebKit

/// The two effects that leave the app, replaceable in tests.
struct SessionEnvironment {
    /// The flag asks for the page to take the current one's place in the history.
    var load: @MainActor (WKWebView, URLRequest, Bool) -> WKNavigation?
    var openExternally: @MainActor (URL) -> Void

    static let live = SessionEnvironment(
        load: { webView, request, replacing in
            guard replacing, let url = request.url else { return webView.load(request) }
            webView.callAsyncJavaScript("location.replace(url)", arguments: ["url": url.absoluteString], in: nil,
                                        in: WebViewFactory.world) { [weak webView] result in
                if case .failure = result { webView?.load(request) }
            }
            return nil
        },
        openExternally: { UIApplication.shared.open($0) }
    )
}

/// One site: its web view, filter state, and everything the interface shows about it.
@MainActor @Observable
final class SiteSession {
    enum Failure: Equatable {
        case load(URL?)
        case crashed
        case redirectLoop
        /// The site sent the app to Safari instead of loading.
        case sentToSafari
    }

    struct Diagnostics {
        var route: RouteClass?
        var tripped: String?
        /// Host and path only; a query can carry sign-in tokens.
        var refused: String?
        var stats: [String: Int] = [:]
    }

    let site: Site
    private(set) var webView: WKWebView?
    private(set) var isPaused = false
    private(set) var toast: Toast?
    var showsSignInNotice = false
    var failure: Failure?
    var diagnostics = Diagnostics()
    var canGoBack = false
    var progress = 1.0

    @ObservationIgnored var onSwitchSite: ((Site, URL) -> Void)?
    @ObservationIgnored let environment: SessionEnvironment
    @ObservationIgnored private(set) var policy: NavigationPolicy
    @ObservationIgnored private var config: BridgeConfig
    @ObservationIgnored private let dataStore: WKWebsiteDataStore
    @ObservationIgnored private var coordinator: SiteCoordinator?

    init(site: Site, enabled: Set<FilterID>, debug: Bool, dataStore: WKWebsiteDataStore,
         environment: SessionEnvironment = .live) {
        self.site = site
        self.dataStore = dataStore
        self.environment = environment
        policy = NavigationPolicy(site: site, enabled: enabled)
        config = BridgeConfig(site: site, enabled: enabled, debug: debug)
    }

    // MARK: - Lifecycle

    /// Creates the web view the first time the site is shown, and recovers one that never loaded.
    func activate() {
        guard webView?.url == nil, failure == nil else { return }
        goHome()
    }

    @discardableResult
    func makeWebViewIfNeeded() -> WKWebView {
        if let webView { return webView }
        let coordinator = SiteCoordinator(session: self)
        let webView = WebViewFactory.make(site: site, dataStore: dataStore, script: WebViewFactory.userScript(for: config),
                                          handler: coordinator)
        coordinator.attach(to: webView)
        self.coordinator = coordinator
        self.webView = webView
        return webView
    }

    func pauseMedia() {
        webView?.pauseAllMediaPlayback()
    }

    /// Drops the web view too, so neither the open page nor its history survives.
    func signOutAndClearData() async {
        webView?.stopLoading()
        webView?.removeFromSuperview()
        coordinator = nil
        webView = nil
        isPaused = false
        failure = nil
        canGoBack = false
        diagnostics = Diagnostics()
        await DataManager.clear(dataStore)
        goHome()
    }

    // MARK: - User actions

    func open(_ url: URL) {
        makeWebViewIfNeeded()
        failure = nil
        coordinator?.userLoad(url)
    }

    func goHome() { open(site.homeURL) }

    /// This scheme always means Safari; a plain https link could open the site's own app.
    func openHomeInSafari() {
        guard let url = URL(string: "x-safari-" + site.homeURL.absoluteString) else { return }
        environment.openExternally(url)
    }

    func goBack() {
        failure = nil
        webView?.goBack()
    }

    func reload() {
        guard let webView, webView.url != nil else { return goHome() }
        failure = nil
        webView.reload()
    }

    func retry() {
        switch failure {
        case .load(let url?): open(url)
        case .redirectLoop, .sentToSafari: goHome()
        default: reload()
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        evaluate(ScriptBuilder.pauseCall(paused))
    }

    // MARK: - Settings

    func apply(enabled: Set<FilterID>, debug: Bool) {
        policy = NavigationPolicy(site: site, enabled: enabled)
        config = BridgeConfig(site: site, enabled: enabled, debug: debug)
        if !debug { diagnostics.stats = [:] }
        guard let webView else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if let script = WebViewFactory.userScript(for: config) { controller.addUserScript(script) }
        evaluate(ScriptBuilder.updateCall(config: config))
        coordinator?.checkCurrentURL()
    }

    /// Only ever called with the fixed `ScriptBuilder` calls; results are ignored.
    private func evaluate(_ call: String) {
        webView?.evaluateJavaScript(call, in: nil, in: WebViewFactory.world, completionHandler: nil)
    }

    // MARK: - Reported by the coordinator

    func pageCommitted() {
        failure = nil
        isPaused = false
        diagnostics = Diagnostics(refused: diagnostics.refused)
    }

    /// The page script already paused itself.
    func pausedByWatchdog() { isPaused = true }

    func showToast(_ message: String) {
        toast = Toast(message: message)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func dismissToast(_ id: Toast.ID) {
        if toast?.id == id { toast = nil }
    }
}
