import JavaScriptCore
import XCTest
@testable import NelCore

final class SettingsAndBridgeTests: XCTestCase {
    func testSites() {
        XCTAssertEqual(Set(Site.allCases.map(\.dataStoreID)).count, Site.allCases.count)
        XCTAssertEqual(Site.owning(host: "Mobile.Twitter.com"), .x)
        XCTAssertEqual(Site.owning(host: "instagram.com"), .instagram)
        XCTAssertNil(Site.owning(host: "l.instagram.com"))
        for host in ["www.tiktok.com", "tiktok.com", "M.TikTok.com"] { XCTAssertEqual(Site.owning(host: host), .tiktok, host) }
        XCTAssertNil(Site.owning(host: "tiktok.com.evil.example"))
        for site in Site.allCases { XCTAssertTrue(site.appHosts.contains(site.homeURL.host()!)) }
    }

    func testSettingsPersist() throws {
        let suite = "nel.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        var changes: [Site] = []
        store.onChange = { changes.append($0) }
        XCTAssertEqual(store.enabled(for: .x).count, 7)
        XCTAssertEqual(store.enabled(for: .instagram).count, 7)
        XCTAssertEqual(store.enabled(for: .tiktok).count, 7)

        XCTAssertFalse(store.isEnabled(.igFollowingFeed), "Following has no stories, so Instagram opens on its normal Home (the user's decision, 2026-12-24)")

        store.setEnabled(false, for: .xExplore)
        store.setEnabled(false, for: .xExplore)
        store.setEnabled(true, for: .igReels)
        XCTAssertEqual(changes, [.x], "only real changes notify")
        XCTAssertEqual(defaults.object(forKey: "filter.x.explore") as? Bool, false)

        let reopened = SettingsStore(defaults: defaults)
        XCTAssertFalse(reopened.isEnabled(.xExplore))
        XCTAssertFalse(reopened.enabled(for: .x).contains(.xExplore))
        XCTAssertEqual(reopened.enabled(for: .instagram).count, 7)
        XCTAssertFalse(reopened.isEnabled(FilterID(rawValue: "nope")))
    }

    func testConfigJSON() throws {
        let config = BridgeConfig(site: .x, enabled: [.xNags, .xExplore, .igReels], debug: true)
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(BridgeConfig.self, from: data), config)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["v", "site", "enabled", "routes", "home", "debug"])
        XCTAssertEqual(json["enabled"] as? [String], ["x.explore", "x.nags"])
        XCTAssertEqual(json["home"] as? String, "/home")
        XCTAssertEqual(BridgeConfig(site: .instagram, enabled: [], debug: false).home, "/")
        XCTAssertEqual(BridgeConfig(site: .tiktok, enabled: [], debug: false).home, "/following")
        let explore = try XCTUnwrap((json["routes"] as? [[String: Any]])?.first { $0["blockedBy"] != nil && $0["cls"] as? String == "explore" })
        XCTAssertEqual(explore["blockedBy"] as? String, "x.explore")
        XCTAssertNotNil(explore["pattern"] as? String)
    }

    func testMessagesAccepted() {
        let cases: [([String: Any], BridgeMessage)] = [
            (["v": 1, "type": "ready", "path": "/"], .ready(path: "/")),
            (["v": 1.0, "type": "route", "path": "/reels/", "cls": "reelsFeed", "blocked": true], .route(path: "/reels/", cls: .reelsFeed, blocked: true)),
            (["v": 1, "type": "tripped", "path": "/", "reason": "guard", "rule": "ig.a"], .tripped(path: "/", reason: "guard", rule: "ig.a")),
            (["v": 1, "type": "tripped", "path": "/", "reason": "emptyMain", "rule": NSNull()], .tripped(path: "/", reason: "emptyMain", rule: nil)),
            (["v": 1, "type": "tripped", "path": "/", "reason": "emptyMain"], .tripped(path: "/", reason: "emptyMain", rule: nil)),
            (["v": 1, "type": "behavior", "id": "x.forYou", "ok": false], .behavior(id: "x.forYou", ok: false)),
            (["v": 1, "type": "stats", "counts": ["a": 2, "b": 0]], .stats(["a": 2, "b": 0])),
            (["v": 1, "type": "ready", "path": "/" + String(repeating: "a", count: 255)], .ready(path: "/" + String(repeating: "a", count: 255))),
        ]
        for (body, expected) in cases { XCTAssertEqual(BridgeMessage(body: body), expected, "\(body)") }
    }

    func testMessagesRejected() {
        let long = "/" + String(repeating: "a", count: 256)
        let bodies: [Any] = [
            "ready", 1, NSNull(), [], [String: Any](),
            ["type": "ready", "path": "/"], ["v": 2, "type": "ready", "path": "/"], ["v": true, "type": "ready", "path": "/"],
            ["v": 1, "type": "nope", "path": "/"], ["v": 1, "type": "ready"], ["v": 1, "type": "ready", "path": 3],
            ["v": 1, "type": "ready", "path": "/", "extra": 1], ["v": 1, "type": "ready", "path": long],
            ["v": 1, "type": "ready", "path": "/?q=secret"], ["v": 1, "type": "ready", "path": "home"],
            ["v": 1, "type": "route", "path": "/", "cls": "nope", "blocked": false],
            ["v": 1, "type": "route", "path": "/", "cls": "home", "blocked": 1],
            ["v": 1, "type": "tripped", "path": "/", "reason": "other"],
            ["v": 1, "type": "tripped", "path": "/", "reason": "guard", "rule": 4],
            ["v": 1, "type": "tripped", "path": "/", "reason": "guard", "rule": long],
            ["v": 1, "type": "behavior", "id": "a", "ok": "yes"],
            ["v": 1, "type": "stats", "counts": ["a": "2"]], ["v": 1, "type": "stats", "counts": ["a": -1]],
            ["v": 1, "type": "stats", "counts": ["a": 1.5]], ["v": 1, "type": "stats", "counts": [long: 1]],
        ]
        for body in bodies { XCTAssertNil(BridgeMessage(body: body), "\(body)") }
    }

    func testScriptsAreValidJavaScript() throws {
        for site in Site.allCases {
            let config = BridgeConfig(site: site, enabled: Set(FilterSet.bundled.filters(for: site).map(\.id)), debug: false)
            let source = try ScriptBuilder.userScriptSource(config: config)
            XCTAssertTrue(source.contains("__nel.boot({"))
            for script in [source, ScriptBuilder.updateCall(config: config), ScriptBuilder.pauseCall(true), ScriptBuilder.pauseCall(false)] {
                try checkSyntax(script)
            }
        }
        XCTAssertEqual(ScriptBuilder.pauseCall(true), "window.__nel&&__nel.setPaused(true);")
    }

    func testScriptDoesNothingOnForeignHosts() throws {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("var window = this, location = { hostname: 'www.facebook.com', pathname: '/' };")
        let config = BridgeConfig(site: .instagram, enabled: [.igReels], debug: false)
        js.evaluateScript(try ScriptBuilder.userScriptSource(config: config))
        js.evaluateScript(ScriptBuilder.updateCall(config: config))
        XCTAssertNil(js.exception)
        XCTAssertTrue(js.evaluateScript("typeof window.__nel === 'undefined'").toBool())
    }

    private func checkSyntax(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let context = try XCTUnwrap(JSGlobalContextCreate(nil))
        defer { JSGlobalContextRelease(context) }
        let source = JSStringCreateWithUTF8CString(script)
        defer { JSStringRelease(source) }
        XCTAssertTrue(JSCheckScriptSyntax(context, source, nil, 1, nil), file: file, line: line)
    }
}
