import CryptoKit
import NelCore
import WebKit
import XCTest
@testable import Nel

extension WebShellTests {
    // MARK: - Replacing the filters

    /// X with nothing but a blocked route, a version no real file has, and a filter the app does not ship.
    private static func newerFile(blocking pattern: String, version: Int = 9_000_000_000) -> FilterFile {
        let entry = FilterEntry(id: "x.lists", default: true, title: ["en": "Lists"], detail: ["en": "Lists"])
        let route = RouteRule(pattern: pattern, cls: .explore, blockedBy: FilterID(rawValue: entry.id))
        return FilterFile(version: version, sites: ["x": SiteFilters(filters: [entry], routes: [route], rules: [])])
    }

    func testNewFiltersWaitForTheNextPage() async throws {
        let session = try await open("https://x.com/someone")
        let old = FilterSet.bundled.version
        session.use(FilterSet(file: Self.newerFile(blocking: "^/lists$")), enabled: [FilterID(rawValue: "x.lists")], debug: false)
        XCTAssertEqual(session.policy.filters.version, old)
        XCTAssertEqual(session.nextPolicy.filters.version, 9_000_000_000)
        var version = try await js(WebViewFactory.versionCall, session, WebViewFactory.world) as? Int
        XCTAssertEqual(version, old)

        // The open page keeps its routes, and a change in Settings still reaches it.
        loads = []
        try await js("history.pushState({}, '', '/lists'); 0", session)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(loads, [])
        session.apply(enabled: [FilterID(rawValue: "x.lists")], debug: false)
        XCTAssertEqual(session.policy.filters.version, old)
        try await js("history.pushState({}, '', '/i/trends'); 0", session)
        try await wait { self.loads == [Site.x.homeURL] && session.webView?.url == Site.x.homeURL && session.progress == 1 }

        // That was a full load: policy and script changed together.
        XCTAssertEqual(session.policy.filters.version, 9_000_000_000)
        version = try await js(WebViewFactory.versionCall, session, WebViewFactory.world) as? Int
        XCTAssertEqual(version, 9_000_000_000)
        try await js("history.pushState({}, '', '/i/trends'); 0", session)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(loads.count, 1)
        try await js("history.pushState({}, '', '/lists'); 0", session)
        try await wait { self.loads.count == 2 }
    }

    /// Stands in for a page that Back brings to life with the script it was opened with.
    func testRestoredPageWithOldFiltersIsLoadedAgain() async throws {
        let session = try await open("https://x.com/someone")
        let coordinator = try XCTUnwrap(session.webView?.navigationDelegate as? SiteCoordinator)
        loads = []
        coordinator.replaceOldPage()
        try await js("__nel.version = 5; 0", session, WebViewFactory.world)
        coordinator.replaceOldPage()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(loads, [], "the filters never changed")

        session.use(.bundled, enabled: [], debug: false)
        coordinator.replaceOldPage()
        try await wait { self.loads.map(\.absoluteString) == ["https://x.com/someone"] && session.progress == 1 }
        coordinator.replaceOldPage()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(loads.count, 1)
    }

    func testModelUpdatesMarksAndRollsBack() async throws {
        let suite = "NelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let key = Curve25519.Signing.PrivateKey()
        let data = try JSONEncoder().encode(Self.newerFile(blocking: "^/lists$", version: 2099010101))
        let transport = FixedTransport(file: data, signature: try key.signature(for: data).base64EncodedData())
        let store = FilterStore(directory: folder, defaults: defaults, keys: [key.publicKey.rawRepresentation.base64EncodedString()])
        let model = AppModel(defaults: defaults, store: store, transport: transport)
        let fresh = FilterID(rawValue: "x.lists")
        model.setEnabled(false, for: .igReels)

        await model.checkFilters(force: true)
        XCTAssertEqual(model.filterCheck, .updated(2099010101))
        XCTAssertTrue(model.filtersAreDownloaded)
        XCTAssertTrue(model.isNew(fresh) && model.isEnabled(fresh))
        for site in Site.allCases { XCTAssertEqual(model.session(for: site).policy.filters, model.filters) }
        model.settingsClosed()
        XCTAssertFalse(model.isNew(fresh))

        model.usesBundledFilters = true
        XCTAssertEqual(model.filters, .bundled)
        XCTAssertFalse(model.isEnabled(.igReels), "choices are kept")
        model.usesBundledFilters = false
        XCTAssertTrue(model.filtersAreDownloaded)

        let session = model.session(for: .x)
        session.tripped(emptiedPage: true)
        session.tripped(emptiedPage: true)
        session.pageCommitted()
        session.tripped(emptiedPage: false)
        XCTAssertTrue(model.filtersAreDownloaded, "one page, and a rule that was switched off")
        session.tripped(emptiedPage: true)
        XCTAssertEqual(model.filters, .bundled)
        XCTAssertEqual(session.policy.filters, .bundled)
    }
}

private struct FixedTransport: FilterTransport {
    let file: Data
    let signature: Data
    func fetch(_ request: URLRequest, limit: Int) async throws -> Data { request.url?.pathExtension == "sig" ? signature : file }
}
