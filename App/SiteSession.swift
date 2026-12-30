import Observation
import NelCore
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
    /// The day's time is up and the page is behind a screen: it plays nothing.
    @ObservationIgnored private var isCovered = false
    private(set) var toast: Toast?
    var showsSignInNotice = false
    var failure: Failure?
    var diagnostics = Diagnostics()
    var canGoBack = false
    var progress = 1.0

    @ObservationIgnored var onSwitchSite: ((Site, URL) -> Void)?
    @ObservationIgnored var onTrip: ((Trip) -> Void)?
    @ObservationIgnored let environment: SessionEnvironment
    /// What the open page runs with.
    @ObservationIgnored private var live: Setup
    /// What the next full page load will run with; its user script is already installed.
    @ObservationIgnored private var next: Setup
    /// The filters were replaced while pages were open, so Back can bring one with the old script to life.
    @ObservationIgnored private(set) var hasOldPages = false
    /// One value per full page load.
    @ObservationIgnored private var page = UUID()
    @ObservationIgnored private let dataStore: WKWebsiteDataStore
    @ObservationIgnored private var coordinator: SiteCoordinator?

    init(site: Site, filters: FilterSet = .bundled, enabled: Set<FilterID>, debug: Bool, dataStore: WKWebsiteDataStore,
         environment: SessionEnvironment = .live) {
        self.site = site
        self.dataStore = dataStore
        self.environment = environment
        live = Setup(site: site, filters: filters, enabled: enabled, debug: debug)
        next = live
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
        live = next
        hasOldPages = false
        let coordinator = SiteCoordinator(session: self)
        let webView = WebViewFactory.make(site: site, dataStore: dataStore, script: next.userScript, handler: coordinator)
        coordinator.attach(to: webView)
        if isCovered { webView.setAllMediaPlaybackSuspended(true) }
        self.coordinator = coordinator
        self.webView = webView
        return webView
    }

    func pauseMedia() {
        webView?.pauseAllMediaPlayback()
    }

    func setCovered(_ covered: Bool) {
        guard covered != isCovered else { return }
        isCovered = covered
        if covered { webView?.endEditing(true) }
        webView?.setAllMediaPlaybackSuspended(covered)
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

    // MARK: - Filters and settings

    /// One set of filters with the choices made in Settings. The policy, the configuration and the script always
    /// come from the same set, so they are only ever replaced together.
    private struct Setup {
        let policy: NavigationPolicy
        let config: BridgeConfig

        init(site: Site, filters: FilterSet, enabled: Set<FilterID>, debug: Bool) {
            policy = NavigationPolicy(site: site, enabled: enabled, filters: filters)
            config = BridgeConfig(site: site, enabled: enabled, debug: debug, filters: filters)
        }

        @MainActor var userScript: WKUserScript? { WebViewFactory.userScript(for: config, filters: policy.filters) }
    }

    /// For what happens inside the open page. Its script runs the same filters.
    var policy: NavigationPolicy { live.policy }

    /// For full navigations: they end in a new page, which runs the newest filters.
    var nextPolicy: NavigationPolicy { next.policy }

    /// Takes effect in the open page at once.
    func apply(enabled: Set<FilterID>, debug: Bool) {
        // A filter that newer filters no longer have keeps its value until this page is gone.
        let known = Set(next.policy.filters.filters(for: site).map(\.id))
        let retired = Set(live.config.enabled.map(FilterID.init)).subtracting(known)
        live = Setup(site: site, filters: live.policy.filters, enabled: enabled.union(retired), debug: debug)
        next = Setup(site: site, filters: next.policy.filters, enabled: enabled, debug: debug)
        if !debug { diagnostics.stats = [:] }
        guard webView != nil else { return }
        replaceUserScript()
        evaluate(ScriptBuilder.updateCall(config: live.config))
        coordinator?.checkCurrentURL()
    }

    /// Takes effect at the next full page load. The open page keeps its script, and the policy that goes with it.
    func use(_ filters: FilterSet, enabled: Set<FilterID>, debug: Bool) {
        next = Setup(site: site, filters: filters, enabled: enabled, debug: debug)
        guard webView != nil else { return live = next }
        hasOldPages = true
        replaceUserScript()
    }

    private func replaceUserScript() {
        guard let controller = webView?.configuration.userContentController else { return }
        controller.removeAllUserScripts()
        if let script = next.userScript { controller.addUserScript(script) }
    }

    /// Only ever called with the fixed `ScriptBuilder` calls; results are ignored.
    private func evaluate(_ call: String) {
        webView?.evaluateJavaScript(call, in: nil, in: WebViewFactory.world, completionHandler: nil)
    }

    // MARK: - Reported by the coordinator

    /// Something a safety stop reports. Says nothing about the page itself.
    struct Trip {
        let emptiedPage: Bool
        /// Version of the filters the page runs.
        let version: Int
        let page: UUID
    }

    func pageCommitted() {
        live = next
        page = UUID()
        failure = nil
        isPaused = false
        diagnostics = Diagnostics(refused: diagnostics.refused)
    }

    /// - emptiedPage: the page script already paused itself. Other trips switch off a single rule.
    func tripped(emptiedPage: Bool) {
        if emptiedPage { isPaused = true }
        onTrip?(Trip(emptiedPage: emptiedPage, version: policy.filters.version, page: page))
    }

    func showToast(_ message: String) {
        toast = Toast(message: message)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func dismissToast(_ id: Toast.ID) {
        if toast?.id == id { toast = nil }
    }
}
