import NelCore
import WebKit
import XCTest
@testable import Nel

/// Real web views with the app's own configuration. Every main-frame load is served from a local
/// string, so nothing here reaches the network or depends on the sites' filter rules.
@MainActor
final class WebShellTests: XCTestCase {
    private var stores: [UUID] = []
    private var window: UIWindow!
    var loads: [URL] = []
    private var replacements: [Bool] = []
    private var opened: [URL] = []

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        loads = []
        opened = []
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        // Best effort: a store still held by a closing web view is refused.
        for id in stores { try? await WKWebsiteDataStore.remove(forIdentifier: id) }
        stores = []
    }

    // MARK: - Story ads

    /// The fixtures run on a Mac, which has no touch events. Here the page moves on touches alone, and
    /// cancels them, so a click after one would show as an extra move.
    func testStoryAdsAreSkippedByTouchInBothDirections() async throws {
        let session = makeSession(.instagram) { _ in """
        <meta name="viewport" content="width=device-width">
        <main style="height:100vh"><div style="position:absolute;top:20px;left:16px"><span id="label"></span></div>
        <div id="zones" style="position:absolute;top:80px;left:0;right:0;bottom:0"></div></main>
        <script>
        const list = ['ana', 'ad', 'beto'], moves = [];
        let at = 0;
        function draw() { label.textContent = list[at] === 'ad' ? 'Sponsored' : '2 h' }
        function go(by) { moves.push(by); at += by; history.pushState({}, '', '/stories/' + list[at] + '/1/'); draw() }
        zones.addEventListener('touchend', (e) => { e.preventDefault(); go(e.changedTouches[0].clientX < innerWidth / 2 ? -1 : 1) });
        zones.addEventListener('click', () => go(1));
        function touch(x) {
          const t = new Touch({ identifier: 7, target: zones, clientX: x, clientY: 300 });
          for (const type of ['touchstart', 'touchend']) {
            const on = type === 'touchstart' ? [t] : [];
            zones.dispatchEvent(new TouchEvent(type, { bubbles: true, cancelable: true, touches: on, targetTouches: on, changedTouches: [t] }));
          }
        }
        draw();
        </script>
        """ }
        session.open(URL(string: "https://www.instagram.com/stories/ana/1/")!)
        try await wait { session.webView?.isLoading == false && session.progress == 1 }

        try await js("touch(innerWidth - 20); 0", session)
        try await Task.sleep(for: .seconds(3))
        let forwards = try await js("moves.join()", session) as? String
        XCTAssertEqual(forwards, "1,1")
        try await js("touch(20); 0", session)
        try await Task.sleep(for: .seconds(3))
        let both = try await js("moves.join()", session) as? String
        XCTAssertEqual(both, "1,1,-1,-1")
    }

    // MARK: - Configuration

    /// The window is always dark, but a page must see the iPhone's own light or dark setting.
    func testSiteFollowsTheSystemStyleInsideADarkWindow() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let view = SystemStyleView()
        let page = WKWebView()
        view.addSubview(page)
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        for style in [UIUserInterfaceStyle.light, .dark] {
            scene.traitOverrides.userInterfaceStyle = style
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(window.traitCollection.userInterfaceStyle, .dark)
            let seesDark = try await page.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool
            XCTAssertEqual(seesDark, style == .dark)
        }
        scene.traitOverrides.remove(UITraitUserInterfaceStyle.self)
    }

    func testOnlyXIdentifiesAsSafari() async throws {
        let session = try await open("https://x.com/someone")
        let agent = try await js("navigator.userAgent", session) as? String ?? ""
        XCTAssertTrue(agent.hasSuffix(" " + WebViewFactory.safariSuffix), agent)
    }

    func testFieldBarDoesNotCoverThePage() {
        XCTAssertNil(makeSession(.instagram).webView?.inputAccessoryView)
    }

    func testInstagramAndTikTokUserAgentsAreNotCustomised() {
        for site in [Site.instagram, .tiktok] {
            let webView = makeSession(site).makeWebViewIfNeeded()
            XCTAssertTrue((webView.customUserAgent ?? "").isEmpty, site.rawValue)
            XCTAssertEqual(webView.configuration.applicationNameForUserAgent,
                           WKWebViewConfiguration().applicationNameForUserAgent, site.rawValue)
        }
    }

    func testEachSiteHasItsOwnPersistentStore() {
        let siteStores = Site.allCases.map(DataManager.store(for:))
        XCTAssertTrue(siteStores.allSatisfy(\.isPersistent))
        XCTAssertEqual(siteStores.map(\.identifier), Site.allCases.map(\.dataStoreID))
        XCTAssertEqual(Set(siteStores.map(\.identifier)).count, Site.allCases.count)
    }

    func testEveryStringExistsInBothLanguages() throws {
        let filters = Site.allCases.flatMap(FilterSet.bundled.filters(for:))
        XCTAssertEqual(filters.count, 22)
        let privacy = ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSPhotoLibraryAddUsageDescription"]
        var keys: [Set<String>] = []
        for language in ["en", "es"] {
            let table = try strings("Localizable", language)
            for info in filters {
                XCTAssertFalse((info.title[language] ?? "").isEmpty, "\(language) \(info.id.rawValue)")
                XCTAssertFalse((info.detail[language] ?? "").isEmpty, "\(language) \(info.id.rawValue)")
            }
            let info = try strings("InfoPlist", language)
            for key in privacy { XCTAssertFalse((info[key] ?? "").isEmpty, "\(language) \(key)") }
            keys.append(Set(table.keys))
        }
        XCTAssertEqual(keys[0], keys[1])
    }

    // MARK: - Navigation

    /// A page kept for Back freezes X's shared worker, and the next page never gets past its splash screen.
    func testNewPageReplacesTheOpenOneOnXOnly() async throws {
        for (first, second, expected) in [("https://x.com/home", "https://x.com/nasa", [false, true]),
                                          ("https://www.instagram.com/a/", "https://www.instagram.com/b/", [false, false])] {
            replacements = []
            let session = try await open(first)
            session.open(URL(string: second)!)
            XCTAssertEqual(replacements, expected, first)
        }
    }

    func testScriptRunsAndPageSeesNoHandler() async throws {
        let session = try await open("https://x.com/someone")
        let engine = try await js("typeof window.__nel", session, WebViewFactory.world)
        XCTAssertEqual(engine as? String, "object")
        let leaked = try await js("typeof window.__nel + typeof (window.webkit||{}).messageHandlers?.nel", session)
        XCTAssertEqual(leaked as? String, "undefinedundefined")
    }

    func testPushStateToBlockedRouteGoesHome() async throws {
        let session = try await open("https://x.com/someone")
        loads = []
        try await js("history.pushState({}, '', '/i/trends'); 0", session)
        try await wait { self.loads == [Site.x.homeURL] && session.webView?.url == Site.x.homeURL && session.progress == 1 }
        XCTAssertNotNil(session.toast)
        XCTAssertNil(session.failure)
    }

    func testInstagramBlockPassesThroughHomeRewriteWithoutTrippingLimiter() async throws {
        let session = try await open("https://www.instagram.com/someone/")
        loads = []
        for round in 1...2 {
            try await js("history.pushState({}, '', '/reels/'); 0", session)
            try await wait { self.loads.count == round * 2 && session.webView?.url?.query() == "variant=following" && session.progress == 1 }
        }
        XCTAssertEqual(loads.map(\.absoluteString), Array(repeating: ["https://www.instagram.com/", "https://www.instagram.com/?variant=following"], count: 2).flatMap { $0 })
        XCTAssertNil(session.failure)
    }

    func testBlockedTapWhileHomeStaysPutAndExplains() async throws {
        let session = try await open("https://x.com/home")
        loads = []
        try await js("window.kept = 1; location.href = '/i/trends'; 0", session)
        try await wait { session.toast != nil }
        XCTAssertEqual(loads, [])
        let kept = try await js("window.kept", session)
        XCTAssertEqual(kept as? Int, 1)
    }

    func testSiteThatKeepsReturningToBlockedRouteEndsInError() async throws {
        let session = makeSession(.x) { _ in "<script>history.replaceState({}, '', '/i/trends')</script><main>x</main>" }
        session.open(Site.x.homeURL)
        try await wait { session.failure == .redirectLoop }
        // The user's load, two limited redirects, one last try at home.
        XCTAssertEqual(loads.count, 4)
    }

    func testPinnedReelIsReloadedWhenThePageAdvances() async throws {
        let session = try await open("https://www.instagram.com/reel/AAA/")
        loads = []
        try await js("history.pushState({}, '', '/reel/BBB/'); 0", session)
        try await wait { self.loads.map { $0.path() } == ["/reel/AAA/"] }
    }

    func testCustomSchemesAndStoresAreCancelled() async throws {
        let session = try await open("https://www.instagram.com/someone/")
        loads = []
        let before = session.webView?.url
        for target in ["instagram://user?username=a", "itms-apps://itunes.apple.com/app/id1", "https://apps.apple.com/app/id1"] {
            try await js("var a = document.createElement('a'); a.href = '\(target)'; document.body.append(a); a.click(); 0", session)
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(session.webView?.url, before)
        XCTAssertEqual(loads, [])
        XCTAssertEqual(opened, [])
        XCTAssertNil(session.failure)
    }

    func testSiteThatSendsTheAppToSafariExplainsItself() async throws {
        let session = try await open("https://x.com/someone")
        let leave = "location.href = 'x-safari-https://redirect.x.com/home?token=secret'; 0"
        try await js(leave, session)
        try await wait { session.webView?.url == Site.x.signInURL && session.webView?.isLoading == false }
        XCTAssertNil(session.failure, "signed out, X still allows its sign-in page")
        try await js(leave, session)
        try await wait { session.failure == .sentToSafari }
        XCTAssertEqual(session.diagnostics.refused, "x-safari-https://redirect.x.com/home")
        XCTAssertEqual(opened, [], "leaving the app is the person's choice")
        session.openHomeInSafari()
        XCTAssertEqual(opened.map(\.absoluteString), ["x-safari-https://x.com/home"])
        session.retry()
        try await wait { session.failure == nil && session.webView?.url == Site.x.homeURL }
    }

    func testLinksLeaveTheAppOrSwitchSite() async throws {
        let session = try await open("https://x.com/someone")
        loads = []
        var switched: [String] = []
        session.onSwitchSite = { switched.append("\($0.rawValue) \($1.absoluteString)") }
        func tap(_ url: String, blank: Bool = false) async throws {
            try await js("var a = document.createElement('a'); a.href = '\(url)'; a.target = '\(blank ? "_blank" : "")'; document.body.append(a); a.click(); 0", session)
        }
        try await tap("https://example.com/a")
        try await wait { self.opened.map(\.absoluteString) == ["https://example.com/a"] }
        try await tap("https://example.com/b", blank: true)
        try await wait { self.opened.count == 2 }
        try await tap("https://instagram.com/p/1/")
        try await wait { switched == ["instagram https://www.instagram.com/p/1/"] }
        try await tap("https://tiktok.com/@nasa/video/1")
        try await wait { switched.last == "tiktok https://www.tiktok.com/@nasa/video/1" }
        try await tap("https://accounts.google.com/x")
        try await wait { session.showsSignInNotice }
        XCTAssertEqual(loads, [])
        try await tap("https://x.com/other", blank: true)
        try await wait { self.loads.map(\.absoluteString) == ["https://x.com/other"] }
    }

    // MARK: - Messages

    func testMessagesDriveBannerAndDiagnostics() async throws {
        let session = try await open("https://x.com/someone")
        try await post("{v:1,type:'stats',counts:{a:3}}", session)
        try await wait { session.diagnostics.stats == ["a": 3] }
        try await post("{v:1,type:'tripped',path:'/someone',reason:'guard',rule:'r'}", session)
        try await wait { session.diagnostics.tripped != nil }
        XCTAssertFalse(session.isPaused, "a single disabled rule does not pause the page")
        try await post("{v:1,type:'tripped',path:'/someone',reason:'emptyMain',rule:null}", session)
        try await wait { session.isPaused }
        session.setPaused(false)
        XCTAssertFalse(session.isPaused)
    }

    func testMessagesFromFramesAndOtherHostsAreIgnored() async throws {
        let session = makeSession(.instagram) { _ in "<iframe srcdoc='<p>x</p>'></iframe>" }
        let webView = session.makeWebViewIfNeeded()
        let source = "if (window !== top) webkit.messageHandlers.nel.postMessage({v:1,type:'stats',counts:{frame:1}});"
        webView.configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: WebViewFactory.world))
        session.open(URL(string: "https://www.instagram.com/someone/")!)
        try await wait { session.webView?.url != nil && session.progress == 1 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(session.diagnostics.stats["frame"])

        session.open(URL(string: "https://www.facebook.com/login")!)
        try await wait { session.webView?.url?.host() == "www.facebook.com" && session.progress == 1 }
        try await post("{v:1,type:'stats',counts:{facebook:1}}", session)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(session.diagnostics.stats["facebook"])

        XCTAssertTrue(SiteCoordinator.accepts(isMainFrame: true, scheme: "https", host: "x.com", site: .x))
        XCTAssertFalse(SiteCoordinator.accepts(isMainFrame: false, scheme: "https", host: "x.com", site: .x))
        XCTAssertFalse(SiteCoordinator.accepts(isMainFrame: true, scheme: "http", host: "x.com", site: .x))
        XCTAssertFalse(SiteCoordinator.accepts(isMainFrame: true, scheme: "https", host: "x.com", site: .instagram))
    }

    // MARK: - Settings and data

    func testSettingsPersistAndReachTheOpenPage() async throws {
        let suite = "NelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        XCTAssertTrue(model.isEnabled(.xExplore))
        model.setEnabled(false, for: .xExplore)
        model.select(.x)
        let relaunched = AppModel(defaults: defaults)
        XCTAssertFalse(relaunched.isEnabled(.xExplore))
        XCTAssertTrue(relaunched.isEnabled(.igReels))
        XCTAssertEqual(relaunched.selected, .x)

        let session = try await open("https://x.com/someone")
        session.apply(enabled: [], debug: false)
        loads = []
        try await js("history.pushState({}, '', '/i/trends'); 0", session)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(loads, [])
        session.apply(enabled: [.xExplore], debug: false)
        try await wait { self.loads == [Site.x.homeURL] }
    }

    func testClearingOneSiteLeavesTheOther() async throws {
        let ig = try await open("https://www.instagram.com/someone/")
        let x = try await open("https://x.com/someone")
        for session in [ig, x] { try await js("localStorage.setItem('k', 'v'); 0", session) }

        let old = ig.webView
        await ig.signOutAndClearData()
        XCTAssertFalse(ig.webView === old)
        try await wait { ig.webView?.url != nil && ig.progress == 1 }
        let cleared = try await js("localStorage.getItem('k') === null", ig)
        XCTAssertEqual(cleared as? Bool, true)
        let kept = try await js("localStorage.getItem('k')", x)
        XCTAssertEqual(kept as? String, "v")
    }

    func testLinks() {
        XCTAssertEqual(SiteLinks.searchX(" c++ & más ")?.absoluteString, "https://x.com/search?q=c%2B%2B%20%26%20m%C3%A1s&f=user")
        XCTAssertNil(SiteLinks.searchX("  "))
        XCTAssertEqual(SiteLinks.debugTarget("https://x.com/explore")?.site, .x)
        for bad in ["https://example.com", "http://x.com", "https://x.com.evil.test/", "x.com", "javascript:1"] {
            XCTAssertNil(SiteLinks.debugTarget(bad), bad)
        }
    }

    func testFindsLinkInPastedText() {
        let cases: [(String, Site, String)] = [
            ("https://www.instagram.com/reel/ABC_1-2/?igsh=xyz", .instagram, "https://www.instagram.com/reel/ABC_1-2/?igsh=xyz"),
            ("Mira esto: https://x.com/nasa/status/123?s=20 \u{1F680}", .x, "https://x.com/nasa/status/123?s=20"),
            ("http://twitter.com/nasa", .x, "https://x.com/nasa"),
            ("https://instagr.am/p/ABC", .instagram, "https://www.instagram.com/p/ABC"),
            ("www.instagram.com/p/ABC", .instagram, "https://www.instagram.com/p/ABC"),
            ("https://example.com/a\nhttps://x.com/nasa", .x, "https://x.com/nasa"),
            ("https://www.tiktok.com/@nasa/video/123?_r=1", .tiktok, "https://www.tiktok.com/@nasa/video/123?_r=1"),
            ("Mira: http://m.tiktok.com/@nasa", .tiktok, "https://www.tiktok.com/@nasa"),
            ("https://vm.tiktok.com/ZMabc123/", .tiktok, "https://www.tiktok.com/t/ZMabc123/"),
            ("https://vt.tiktok.com/ZSabc123/?k=1", .tiktok, "https://www.tiktok.com/t/ZSabc123/?k=1"),
        ]
        for (text, site, url) in cases {
            let target = SiteLinks.target(in: text)
            XCTAssertEqual(target?.site, site, text)
            XCTAssertEqual(target?.url.absoluteString, url, text)
        }
        for bad in ["", "hello", "https://example.com", "https://x.com.evil.test/a", "https://vm.tiktok.com.evil.test/a", "javascript:alert(1)", "nasa@x.com",
                    "https://example.com/?u=https://x.com/nasa"] {
            XCTAssertNil(SiteLinks.target(in: bad), bad)
        }
    }

    // MARK: - Helpers

    private func makeSession(_ site: Site, html: @escaping (URL) -> String = { _ in "<main style='height:300px'>fixture</main>" }) -> SiteSession {
        let id = UUID()
        stores.append(id)
        let environment = SessionEnvironment(
            load: { [weak self] webView, request, replacing in
                self?.loads.append(request.url!)
                self?.replacements.append(replacing)
                return webView.loadHTMLString("<!doctype html><body>" + html(request.url!), baseURL: request.url)
            },
            openExternally: { [weak self] in self?.opened.append($0) })
        let session = SiteSession(site: site, enabled: Set(FilterSet.bundled.filters(for: site).map(\.id)), debug: false,
                                  dataStore: WKWebsiteDataStore(forIdentifier: id), environment: environment)
        let webView = session.makeWebViewIfNeeded()
        webView.frame = window.bounds
        window.rootViewController?.view.addSubview(webView)
        return session
    }

    func open(_ url: String) async throws -> SiteSession {
        let url = URL(string: url)!
        let session = makeSession(url.host() == "x.com" ? .x : .instagram)
        session.open(url)
        try await wait { session.webView?.url?.host() == url.host() && session.webView?.isLoading == false && session.progress == 1 }
        return session
    }

    @discardableResult
    func js(_ source: String, _ session: SiteSession, _ world: WKContentWorld? = nil) async throws -> Any? {
        try await session.webView!.evaluateJavaScript(source, contentWorld: world ?? .page)
    }

    private func post(_ message: String, _ session: SiteSession) async throws {
        try await js("webkit.messageHandlers.nel.postMessage(\(message)); 0", session, WebViewFactory.world)
    }

    private func strings(_ table: String, _ language: String) throws -> [String: String] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: language))
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }

    @nonobjc func wait(_ timeout: TimeInterval = 30, line: UInt = #line, until condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return XCTFail("timed out; loads: \(loads)", line: line) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
