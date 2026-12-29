import Foundation
import Testing
import WebKit
@testable import NelCore

enum HarnessError: Error { case missingElement(String), missingFixture(String), notReady }

/// Every page is its own web process, so running all tests at once starves them.
struct FewAtOnce: SuiteTrait, TestTrait, TestScoping {
    actor Gate {
        private var free = 6
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func enter() async {
            if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        }
        func leave() {
            if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
        }
    }
    private static let gate = Gate()

    var isRecursive: Bool { true }
    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? { testCase == nil ? nil : self }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        await Self.gate.enter()
        let result: Result<Void, any Error>
        do { result = .success(try await function()) } catch { result = .failure(error) }
        await Self.gate.leave()
        try result.get()
    }
}
extension Trait where Self == FewAtOnce { static var fewAtOnce: Self { Self() } }

/// A fixture in a real WKWebView with the real user script. Nothing reaches the network: every navigation
/// after the initial load is cancelled and recorded. Page timers can still run up to a second late
/// because the page counts as hidden; waits allow for that.
@MainActor
final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private static let world = WKContentWorld.world(name: ScriptBuilder.worldName)

    let webView: WKWebView
    private let site: Site
    private(set) var messages: [BridgeMessage] = []
    private(set) var invalidBodies: [String] = []
    private(set) var navigations: [String] = []
    private var loadStarted = false

    /// - script: false loads the page without nel, for comparison.
    /// - extraRules: JS array source, registered after the site's own rules.
    init(_ fixture: String, at url: String, enabled: Set<FilterID>? = nil, script: Bool = true,
         extraRules: String? = nil, debug: Bool = false, setup: String? = nil) async throws {
        let base = URL(string: url)!
        site = Site.owning(host: base.host()!)!
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.inactiveSchedulingPolicy = .none // the view is in no window
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        super.init()

        let content = configuration.userContentController
        content.add(self, contentWorld: Self.world, name: ScriptBuilder.handlerName)
        if let setup {
            content.addUserScript(WKUserScript(source: setup, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if script {
            var source = try ScriptBuilder.userScriptSource(config: config(enabled, debug: debug))
            if let extraRules {
                source = source.replacingOccurrences(
                    of: "__nel.boot(", with: "__nel.register('\(site.rawValue)', \(extraRules));\n__nel.boot(")
            }
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                               forMainFrameOnly: true, in: Self.world))
        }
        guard let file = Bundle.module.url(forResource: fixture, withExtension: "html", subdirectory: "Fixtures") else {
            throw HarnessError.missingFixture(fixture)
        }
        webView.navigationDelegate = self
        webView.loadHTMLString(try String(contentsOf: file, encoding: .utf8), baseURL: base)
        // TikTok has no <main>.
        guard await eventually(10, { try await self.js("document.readyState === 'complete' && !!document.querySelector('main, #app')") }) else {
            throw HarnessError.notReady
        }
    }

    func config(_ enabled: Set<FilterID>?, debug: Bool = false) -> BridgeConfig {
        BridgeConfig(site: site, enabled: enabled ?? Set(FilterSet.bundled.filters(for: site).map(\.id)), debug: debug)
    }

    // MARK: Page access

    /// Runs in the page's own world, as the site's scripts would.
    func js(_ expression: String) async throws -> Bool { try await value(expression) as? Bool ?? false }
    func number(_ expression: String) async throws -> Double { (try await value(expression) as? NSNumber)?.doubleValue ?? .nan }
    func text(_ expression: String) async throws -> String { try await value(expression) as? String ?? "" }
    func run(_ statements: String) async throws { _ = try await value("(() => { \(statements); return 1 })()") }
    private func value(_ expression: String) async throws -> Any? {
        try await webView.callAsyncJavaScript("return (\(expression))", arguments: [:], in: nil, contentWorld: .page)
    }

    func call(_ source: String) async throws {
        _ = try await webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: Self.world)
    }
    func update(_ enabled: Set<FilterID>) async throws { try await call(ScriptBuilder.updateCall(config: config(enabled))) }
    func setPaused(_ paused: Bool) async throws { try await call(ScriptBuilder.pauseCall(paused)) }

    /// Rendered with a size, with no hidden ancestor. Throws when the element does not exist.
    func isVisible(_ id: String) async throws -> Bool {
        let result = try await text("""
        (() => { const e = document.getElementById('\(id)'); if (!e) return 'missing';
          const r = e.getBoundingClientRect();
          return e.checkVisibility({ visibilityProperty: true }) && r.width > 0 && r.height > 0 ? 'yes' : 'no'; })()
        """)
        if result == "missing" { throw HarnessError.missingElement(id) }
        return result == "yes"
    }

    func expect(hidden: [String] = [], visible: [String] = [], _ location: SourceLocation = #_sourceLocation) async throws {
        for id in hidden { #expect(try await !isVisible(id), "#\(id) should be hidden", sourceLocation: location) }
        for id in visible { #expect(try await isVisible(id), "#\(id) should be visible", sourceLocation: location) }
    }

    /// Markup plus computed layout of everything in the body.
    func snapshot() async throws -> String {
        try await text("""
        document.body.outerHTML + [...document.body.querySelectorAll('*'), document.body].map((e) => {
          const s = getComputedStyle(e), r = e.getBoundingClientRect();
          return [e.tagName, s.display, s.visibility, s.overflowY, s.opacity, s.pointerEvents, r.x, r.y, r.width, r.height].join();
        }).join('\\n')
        """)
    }

    func eventually(_ seconds: Double = 5, _ condition: () async throws -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if (try? await condition()) == true { return true }
            await breathe()
        } while Date() < end
        return false
    }
    func pause(_ seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { await breathe() }
    }
    /// macOS suspends the process of an off-screen page that nobody talks to, and its timers with it.
    private func breathe() async {
        try? await Task.sleep(for: .milliseconds(50))
        _ = try? await js("true")
    }

    // MARK: Delegates

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let parsed = BridgeMessage(body: message.body) { messages.append(parsed) } else { invalidBodies.append("\(message.body)") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if !loadStarted { loadStarted = true; return .allow }
        navigations.append(action.request.url?.path() ?? "")
        return .cancel
    }
}
