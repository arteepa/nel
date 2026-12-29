import CryptoKit
import JavaScriptCore
import XCTest
@testable import NelCore

final class FilterSetTests: XCTestCase {
    private func bundledData() throws -> Data {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/NelCore/Resources")
        return try Data(contentsOf: folder.appending(path: "filters.json"))
    }

    /// One Instagram section; the other sites stay empty. Decoded only: what a set does must not depend on the validator's
    /// limits, which have their own tests.
    private func decoded(filters: String = "", routes: String = "", rules: String = "") throws -> FilterFile {
        try JSONDecoder().decode(FilterFile.self, from: Data("""
        { "format": 1, "version": 2, "sites": { "instagram": { "filters": [\(filters)], "routes": [\(routes)], "rules": [\(rules)] } } }
        """.utf8))
    }

    private func url(_ path: String, _ site: Site = .instagram) -> URL { URL(string: "https://" + site.homeURL.host()! + path)! }

    // MARK: The bundled file

    func testBundledFileIsComplete() throws {
        let file = try FilterValidator.validate(bundledData())
        XCTAssertEqual(FilterSet(file: file), .bundled)
        XCTAssertEqual(FilterSet.bundled.version, file.version)
        XCTAssertEqual(Set(file.sites.keys), Set(Site.allCases.map(\.rawValue)))

        let all = file.sites.values
        let ruleIDs = all.flatMap(\.rules).map(\.id), filterIDs = all.flatMap(\.filters).map(\.id)
        XCTAssertEqual(ruleIDs.count, 35)
        XCTAssertEqual(filterIDs.count, 22)
        XCTAssertEqual(Set(ruleIDs).count, ruleIDs.count)
        XCTAssertEqual(Set(filterIDs).count, filterIDs.count)

        for (name, site) in file.sites {
            let catalog = Set(site.filters.map { FilterID(rawValue: $0.id) })
            for rule in site.rules {
                XCTAssertTrue(catalog.contains(rule.filter), rule.id)
                XCTAssertFalse((rule.note ?? "").isEmpty, "\(rule.id): say whether it was seen live or is a guess")
            }
            for route in site.routes {
                XCTAssertNoThrow(try NSRegularExpression(pattern: route.pattern), route.pattern)
                XCTAssertFalse([.auth, .settings, .dm].contains(route.cls), "\(route.pattern) belongs in ProtectedRoutes")
                for filter in [route.blockedBy, route.rewrittenBy, route.pinnedBy].compactMap({ $0 }) {
                    XCTAssertTrue(catalog.contains(filter), "\(name) \(route.pattern)")
                }
            }
            for entry in site.filters {
                for language in ["en", "es"] {
                    XCTAssertFalse((entry.title[language] ?? "").isEmpty, "\(entry.id) \(language)")
                    XCTAssertFalse((entry.detail[language] ?? "").isEmpty, "\(entry.id) \(language)")
                }
            }
        }
    }

    func testBundledSetKeepsEverythingInTheFile() throws {
        let file = try FilterValidator.validate(bundledData())
        for site in Site.allCases {
            let data = try XCTUnwrap(file.sites[site.rawValue]), floor = ProtectedRoutes.routes(for: site)
            XCTAssertEqual(FilterSet.bundled.rules(for: site), data.rules)
            XCTAssertEqual(FilterSet.bundled.routes(for: site), floor + data.routes)
            XCTAssertEqual(FilterSet.bundled.filters(for: site).map(\.id.rawValue), data.filters.map(\.id))
        }
    }

    func testNamedFiltersExist() {
        let named: [FilterID] = [.igReels, .igFeedReels, .igExplore, .igSuggested, .igAds, .igFollowingFeed, .igNags, .igMute,
                                 .xForYou, .xExplore, .xWhoToFollow, .xPromoted, .xImmersive, .xNags, .xMute,
                                 .ttForYou, .ttExplore, .ttLive, .ttOneVideo, .ttSuggested, .ttNags, .ttMute]
        XCTAssertEqual(Site.allCases.flatMap(FilterSet.bundled.filters(for:)).map(\.id), named)
    }

    func testTextsFallBackToEnglishThenTheID() {
        let info = FilterInfo(id: .igAds, site: .instagram, title: ["en": "Ads", "es": "Anuncios"], detail: ["en": "D"], defaultOn: true)
        XCTAssertEqual(info.title(for: "es"), "Anuncios")
        XCTAssertEqual(info.title(for: "fr"), "Ads")
        XCTAssertEqual(info.detail(for: "es"), "D")
        let bare = FilterInfo(id: .igAds, site: .instagram, title: [:], detail: [:], defaultOn: true)
        XCTAssertEqual(bare.title(for: "es"), "ig.ads")
        XCTAssertEqual(bare.detail(for: "es"), "")
    }

    // MARK: Protected routes

    func testProtectedRoutesWinOverTheFile() throws {
        let hostile = try decoded(filters: #"{ "id": "t.f", "default": true, "title": {}, "detail": {} }"#, routes: """
        { "pattern": "^/accounts/login", "cls": "home", "blockedBy": "t.f", "redirect": "/evil/" },
        { "pattern": "^/direct/", "cls": "home", "rewrittenBy": "t.f", "redirect": "/evil/" },
        { "pattern": "^/", "cls": "home", "blockedBy": "t.f", "redirect": "/ok/" }
        """)
        let set = FilterSet(file: hostile), enabled: Set = [FilterID(rawValue: "t.f")]
        let policy = NavigationPolicy(site: .instagram, enabled: enabled, filters: set)
        for (path, cls) in [("/accounts/login/", RouteClass.auth), ("/accounts/login", .auth), ("/direct/", .dm), ("/direct/t/1/", .dm)] {
            XCTAssertEqual(policy.classify(url(path)), cls, path)
            XCTAssertFalse(policy.isBlocked(url(path)), path)
            XCTAssertEqual(policy.decide(NavRequest(url: url(path), isMainFrame: true, isUserTap: false, opensNewWindow: false, currentURL: nil)), .allow, path)
        }
        XCTAssertTrue(policy.isBlocked(url("/other/")), "the file's own routes are live")

        // The page script gets the same table in the same order.
        let config = BridgeConfig(site: .instagram, enabled: enabled, debug: false, filters: set)
        XCTAssertEqual(Array(config.routes.prefix(2)), ProtectedRoutes.routes(for: .instagram))
        XCTAssertEqual(config.enabled, ["t.f"])
    }

    func testProtectedRoutesHoldWithoutAnyFile() {
        let empty = FilterSet(file: FilterFile(version: 1, sites: [:]))
        for (site, path, cls) in [(Site.instagram, "/challenge/1/", RouteClass.auth), (.x, "/i/flow/login", .auth),
                                  (.x, "/settings/account", .settings), (.x, "/messages/1-2", .dm), (.x, "/i/chat/1", .dm),
                                  (.tiktok, "/login", .auth), (.tiktok, "/passport/web/x", .auth),
                                  (.tiktok, "/setting", .settings), (.tiktok, "/inbox", .dm), (.tiktok, "/messages", .dm)] {
            XCTAssertEqual(NavigationPolicy(site: site, enabled: [], filters: empty).classify(url(path, site)), cls, path)
        }
    }

    // MARK: Sets do not mix

    func testEachSetKeepsItsOwnRoutesAndCatalog() throws {
        let other = FilterSet(file: try decoded(
            filters: #"{ "id": "t.new", "default": false, "title": { "en": "New" }, "detail": {} }"#,
            routes: #"{ "pattern": "^/reels/?$", "cls": "stories" }, { "pattern": "(", "cls": "home" }"#))
        let reels = url("/reels/")
        XCTAssertEqual(NavigationPolicy(site: .instagram, enabled: [.igReels]).classify(reels), .reelsFeed)
        XCTAssertEqual(NavigationPolicy(site: .instagram, enabled: [.igReels], filters: other).classify(reels), .stories)
        XCTAssertEqual(NavigationPolicy(site: .instagram, enabled: [.igReels]).classify(reels), .reelsFeed)
        XCTAssertEqual(other.routes(for: .instagram).count, 3, "a pattern that does not compile costs only its route")

        let suite = "nel.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.setEnabled(false, for: .igReels)
        store.filters = other
        XCTAssertEqual(store.enabled(for: .instagram), [])
        store.setEnabled(true, for: FilterID(rawValue: "t.new"))
        XCTAssertEqual(store.enabled(for: .instagram), [FilterID(rawValue: "t.new")])
        store.filters = .bundled
        XCTAssertFalse(store.isEnabled(.igReels), "choices survive a change of set")
    }

    // MARK: Rules from a later version

    func testRulesThisEngineCannotRunAreSkippedAlone() throws {
        let set = FilterSet(file: try decoded(rules: """
        { "id": "t.first", "filter": "ig.ads", "on": "*", "css": [".a"] },
        { "id": "t.engine", "filter": "ig.ads", "on": "*", "css": [".b"], "engine": 99 },
        { "id": "t.behavior", "filter": "ig.ads", "on": "*", "behavior": "clickEverything" },
        { "id": "t.key", "filter": "ig.ads", "on": "*", "css": [".c"], "onlyIf": { "a": [1] } },
        { "id": "t.class", "filter": "ig.ads", "on": ["home", "shop"], "css": [".d"] },
        { "id": "t.last", "filter": "ig.ads", "on": ["home"], "css": [".e"], "engine": 1, "note": "a private remark" }
        """))
        XCTAssertEqual(set.rules(for: .instagram).map(\.id), ["t.first", "t.last"])

        let config = BridgeConfig(site: .instagram, enabled: [], debug: false, filters: set)
        let source = try ScriptBuilder.userScriptSource(config: config, filters: set)
        for id in ["t.engine", "t.behavior", "t.key", "t.class"] { XCTAssertFalse(source.contains(id), id) }
        XCTAssertFalse(source.contains("a private remark"))
    }

    func testRuleWithUnknownKeysCannotBeWrittenBack() throws {
        let file = try decoded(rules: #"{ "id": "t", "filter": "ig.ads", "on": "*", "css": [".c"], "later": 1 }"#)
        XCTAssertThrowsError(try JSONEncoder().encode(file))
        let bundled = try FilterValidator.validate(bundledData())
        XCTAssertEqual(try FilterValidator.validate(JSONEncoder().encode(bundled)), bundled)
    }

    /// The engine must know every behaviour Swift lets through, and the other way round.
    func testBehaviorsMatchTheEngine() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/NelCore/Resources")
        let engine = try String(contentsOf: folder.appending(path: "engine.js"), encoding: .utf8)
        let list = try XCTUnwrap(engine.firstMatch(of: #/const BEHAVIORS = \{(.+?)\};/#)).1
        let names = list.matches(of: #/(?:^|,)\s*(\w+)/#).map { String($0.1) }
        XCTAssertEqual(Set(names), Engine.behaviors)
    }

    /// What reaches the page is exactly the file's rules, minus `note` and `engine`.
    func testEmittedRulesMatchTheFile() throws {
        for site in Site.allCases {
            let js = try XCTUnwrap(JSContext())
            js.evaluateScript("var got = [], __nel = { register: (s, r) => got.push(s, JSON.stringify(r)), boot() {} };")
            let source = try ScriptBuilder.userScriptSource(config: BridgeConfig(site: site, enabled: [], debug: false))
            let call = try XCTUnwrap(source.split(separator: "\n").last { $0.hasPrefix("__nel.register(") })
            js.evaluateScript(String(call))
            XCTAssertNil(js.exception)
            XCTAssertEqual(js.evaluateScript("got[0]").toString(), site.rawValue)
            let emitted = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(js.evaluateScript("got[1]").toString().utf8)) as? [NSDictionary])
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: bundledData()) as? [String: Any])
            let rules = try XCTUnwrap(((file["sites"] as? [String: Any])?[site.rawValue] as? [String: Any])?["rules"] as? [[String: Any]])
            XCTAssertEqual(emitted, rules.map { $0.filter { !["note", "engine"].contains($0.key) } as NSDictionary })
        }
    }

    // MARK: Strict decoding

    func testMalformedFilesAreRefused() throws {
        func failure(_ text: String) -> FilterValidator.Failure? {
            do { _ = try FilterValidator.validate(Data(text.utf8)); return nil } catch { return error as? FilterValidator.Failure }
        }
        XCTAssertNil(failure(#"{ "format": 1, "version": 1, "sites": {} }"#))
        XCTAssertEqual(failure(#"{ "format": 2, "anything": true }"#), .unsupportedFormat(2))
        let site = { (body: String) in #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "routes": [], "rules": [], \#(body) } } }"# }
        for text in [
            "", "[]", "{", #"{ "version": 1, "sites": {} }"#, #"{ "format": 1, "sites": {} }"#, #"{ "format": 1, "version": "1", "sites": {} }"#,
            #"{ "format": 1, "version": 1, "sites": {}, "hosts": [] }"#, site(#""hosts": []"#),
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "rules": [] } } }"#,
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "rules": [], "routes": [{ "pattern": "^/a", "cls": "nope" }] } } }"#,
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "rules": [], "routes": [{ "pattern": "^/a", "cls": "home", "host": "a" }] } } }"#,
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "routes": [], "rules": [{ "id": "a", "filter": "b", "on": "home" }] } } }"#,
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "routes": [], "rules": [{ "id": "a", "filter": "b", "on": "*", "css": ".a" }] } } }"#,
            #"{ "format": 1, "version": 1, "sites": { "x": { "filters": [{ "id": "a", "default": 1, "title": {}, "detail": {} }], "routes": [], "rules": [] } } }"#,
        ] {
            guard case .malformed = failure(text) else { XCTFail(text); continue }
        }
        XCTAssertEqual(failure(#"{ "format": 1, "version": 1, "sites": { "x": { "filters": [], "routes": [], "rules": [{ "id": "a", "on": "*" }] } } }"#),
                       .malformed(#"sites.x.rules.0: Missing key "filter""#))
    }

    // MARK: Signature

    func testSignature() throws {
        let key = Curve25519.Signing.PrivateKey(), other = Curve25519.Signing.PrivateKey()
        func text(_ k: Curve25519.Signing.PrivateKey) -> String { k.publicKey.rawRepresentation.base64EncodedString() }
        let data = try bundledData()
        let raw = try key.signature(for: data), signature = Data(raw.base64EncodedString().utf8)

        XCTAssertTrue(FilterSignature.verify(data, signature: signature, keys: [text(key)]))
        XCTAssertTrue(FilterSignature.verify(data, signature: signature + Data("\n".utf8), keys: ["junk", text(other), text(key)]))

        XCTAssertFalse(FilterSignature.verify(data, signature: signature, keys: [text(other)]))
        XCTAssertFalse(FilterSignature.verify(data, signature: signature, keys: []))
        XCTAssertFalse(FilterSignature.verify(data, signature: signature), "no keys in the app yet")
        XCTAssertFalse(FilterSignature.verify(data, signature: signature, keys: ["", "junk", "AAAA"]))

        var changed = data
        changed[changed.count / 2] ^= 1
        XCTAssertFalse(FilterSignature.verify(changed, signature: signature, keys: [text(key)]))
        XCTAssertFalse(FilterSignature.verify(data + Data("\n".utf8), signature: signature, keys: [text(key)]))
        var flipped = raw
        flipped[0] ^= 1
        for bad in [Data(), Data("garbage".utf8), Data([0xFF, 0x00]), raw, Data(flipped.base64EncodedString().utf8),
                    Data(raw.dropLast().base64EncodedString().utf8)] {
            XCTAssertFalse(FilterSignature.verify(data, signature: bad, keys: [text(key)]))
        }
    }
}
