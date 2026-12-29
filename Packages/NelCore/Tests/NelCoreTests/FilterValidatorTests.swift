import XCTest
@testable import NelCore

final class FilterValidatorTests: XCTestCase {
    private typealias Failure = FilterValidator.Failure
    private typealias Object = [String: Any]

    // MARK: A small valid file to break

    private let entry: Object = ["id": "t.f", "default": true, "title": ["en": "Title", "es": "Título"], "detail": ["en": "Detail"]]
    private let css: Object = ["id": "t.css", "filter": "t.f", "on": ["home"], "css": ["article:has(a[href=\"/x\"])"]]
    private let dom: Object = ["id": "t.dom", "filter": "t.f", "on": "*", "match": "article span", "up": "article", "text": ["Ad"]]
    private let route: Object = ["pattern": "^/a/([a-z]+)/?$", "cls": "post", "blockedBy": "t.f", "redirect": "/b/$1/", "pinGroup": 1]

    private func file(site: String = "x", filters: [Object]? = nil, routes: [Object]? = nil, rules: [Object]? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": 1, "version": 1, "sites": [site: [
            "filters": filters ?? [entry], "routes": routes ?? [route], "rules": rules ?? [css, dom],
        ]]] as Object)
    }

    private func failure(_ data: Data) -> Failure? {
        do { _ = try FilterValidator.validate(data); return nil } catch { return error as? Failure }
    }
    private func with(_ object: Object, _ changes: [String: Any?]) -> Object {
        changes.reduce(into: object) { $0[$1.key] = $1.value }
    }
    /// What happens to the file when one thing in it is changed. A nil value removes the key.
    private func failure(entry changes: [String: Any?]) throws -> Failure? { try failure(file(filters: [with(entry, changes)])) }
    private func failure(css changes: [String: Any?], site: String = "x") throws -> Failure? { try failure(file(site: site, rules: [with(css, changes)])) }
    private func failure(dom changes: [String: Any?]) throws -> Failure? { try failure(file(rules: [with(dom, changes)])) }
    private func failure(route changes: [String: Any?]) throws -> Failure? { try failure(file(routes: [with(route, changes)])) }

    private func bundledFile() throws -> (Data, FilterFile) {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/NelCore/Resources")
        let data = try Data(contentsOf: folder.appending(path: "filters.json"))
        return (data, try FilterValidator.validate(data))
    }

    func testValidFilesPass() throws {
        let (_, bundled) = try bundledFile()
        XCTAssertEqual(FilterSet(file: bundled), .bundled)
        for site in Site.allCases { XCTAssertNil(failure(try file(site: site.rawValue))) }
        // Missing sites do what empty ones do.
        XCTAssertNil(failure(Data(#"{ "format": 1, "version": 1, "sites": {} }"#.utf8)))
    }

    // MARK: Size

    func testSize() throws {
        let valid = try file(), limit = FilterValidator.maxBytes
        XCTAssertNil(failure(valid + Data(repeating: 0x20, count: limit - valid.count)))
        XCTAssertEqual(failure(valid + Data(repeating: 0x20, count: limit - valid.count + 1)), .tooLarge(limit + 1))
        XCTAssertEqual(failure(Data(repeating: 0x5B, count: limit + 1)), .tooLarge(limit + 1), "before any parsing")
    }

    func testCounts() throws {
        func many(_ n: Int, _ object: Object, _ key: String, _ value: (Int) -> String) -> [Object] { (0..<n).map { with(object, [key: value($0)]) } }
        let rules = { (n: Int) in many(n, self.css, "id") { "r\($0)" } }
        let routes = { (n: Int) in many(n, self.route, "pattern") { "^/a\($0)/(b)" } }
        let filters = { (n: Int) in [self.entry] + many(n - 1, self.entry, "id") { "f\($0)" } }
        XCTAssertNil(failure(try file(filters: filters(50), routes: routes(100), rules: rules(200))))
        XCTAssertEqual(failure(try file(rules: rules(201))), .tooMany("rules", in: "x"))
        XCTAssertEqual(failure(try file(routes: routes(101))), .tooMany("routes", in: "x"))
        XCTAssertEqual(failure(try file(filters: filters(51))), .tooMany("filters", in: "x"))
        XCTAssertNil(try failure(dom: ["text": (0..<20).map { "Ad \($0)" }]))
        XCTAssertEqual(try failure(dom: ["text": (0..<21).map { "Ad \($0)" }]), .tooMany("text", in: "t.dom"))
    }

    func testLengths() throws {
        func s(_ n: Int) -> String { String(repeating: "a", count: n) }
        XCTAssertNil(try failure(css: ["css": ["." + s(299)], "note": s(300)]))
        XCTAssertEqual(try failure(css: ["css": ["." + s(300)]]), .tooLong("css", in: "t.css"))
        XCTAssertEqual(try failure(css: ["curtain": ["." + s(300)]]), .tooLong("curtain", in: "t.css"))
        XCTAssertEqual(try failure(css: ["note": s(301)]), .tooLong("note", in: "t.css"))
        for key in ["match", "up", "unless"] { XCTAssertEqual(try failure(dom: [key: "." + s(300)]), .tooLong(key, in: "t.dom")) }
        XCTAssertNil(try failure(dom: ["text": [s(60)]]))
        XCTAssertEqual(try failure(dom: ["text": [s(61)]]), .tooLong("text", in: "t.dom"))
        XCTAssertNil(try failure(entry: ["title": ["en": s(60)], "detail": ["en": s(200)]]))
        XCTAssertEqual(try failure(entry: ["title": ["en": s(61)]]), .tooLong("title.en", in: "t.f"))
        XCTAssertEqual(try failure(entry: ["detail": ["en": "a", "es": s(201)]]), .tooLong("detail.es", in: "t.f"))
        XCTAssertEqual(try failure(entry: ["title": ["en": "a" + String(repeating: "\u{301}", count: 60)]]), .tooLong("title.en", in: "t.f"),
                       "one visible character, 61 units")
        XCTAssertNil(try failure(route: ["pattern": "^/(a)" + s(195)]))
        XCTAssertEqual(try failure(route: ["pattern": "^/(a)" + s(196)]), .tooLong("pattern", in: "^/(a)" + s(196)))
        XCTAssertNil(try failure(route: ["redirect": "/" + s(199)]))
        XCTAssertEqual(try failure(route: ["redirect": "/" + s(200)]), .tooLong("redirect", in: "^/a/([a-z]+)/?$"))
    }

    // MARK: Names and texts

    func testNames() throws {
        XCTAssertNil(failure(try file(filters: [entry, with(entry, ["id": "A.b-c_9"])])))
        for bad in ["", "1a", ".a", "_a", "a b", "a\"]", "a\n", "é", "a,b", String(repeating: "a", count: 65)] {
            XCTAssertEqual(try failure(css: ["id": bad]), .badID(bad))
            XCTAssertEqual(try failure(entry: ["id": bad]), .badID(bad))
            XCTAssertEqual(try failure(css: ["on": ["home", bad]]), .badID(bad))
            XCTAssertEqual(try failure(css: ["behavior": bad]), .badID(bad))
        }
        for name in ["auth", "settings", "dm"] {
            XCTAssertEqual(try failure(css: ["on": ["home", name]]), .protectedScope(name, in: "t.css"))
        }
        XCTAssertEqual(failure(try file(rules: [css, css])), .duplicateID("t.css"))
        XCTAssertEqual(failure(try file(filters: [entry, entry])), .duplicateID("t.f"))
    }

    func testReferences() throws {
        XCTAssertEqual(try failure(css: ["filter": "ig.ads"]), .unknownFilter("ig.ads", in: "t.css"))
        for key in ["blockedBy", "rewrittenBy", "pinnedBy"] {
            XCTAssertEqual(try failure(route: [key: "ig.ads"]), .unknownFilter("ig.ads", in: "^/a/([a-z]+)/?$"))
        }
        // The other site's catalog does not count.
        let two: Object = ["format": 1, "version": 1, "sites": [
            "instagram": ["filters": [entry], "routes": [], "rules": []], "x": ["filters": [], "routes": [], "rules": [css]]]]
        XCTAssertEqual(failure(try JSONSerialization.data(withJSONObject: two)), .unknownFilter("t.f", in: "t.css"))
    }

    /// A file for a later version may have a site this one does not know. It costs that site, not the update.
    func testUnknownSites() throws {
        let known: Object = ["filters": [entry], "routes": [route], "rules": [css, dom]]
        func both(_ name: String, _ contents: Object) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["format": 1, "version": 1, "sites": ["x": known, name: contents]] as Object)
        }
        // Even contents that would be refused elsewhere: they are never used.
        // Nor does a route class or a key of a later version cost the file.
        let later: Object = ["filters": [], "routes": [["pattern": "^/a", "cls": "marketplace"]], "rules": [], "extra": 1]
        for contents in [known, ["filters": [], "routes": [], "rules": [with(css, ["css": ["body"]])]], later] {
            let set = FilterSet(file: try FilterValidator.validate(try both("facebook", contents)))
            XCTAssertEqual(set.filters(for: .x).map(\.id.rawValue), ["t.f"])
            XCTAssertEqual(set.rules(for: .x).map(\.id), ["t.css", "t.dom"])
            XCTAssertEqual(set.routes(for: .x).last?.pattern, "^/a/([a-z]+)/?$")
            for site in Site.allCases where site != .x { XCTAssertEqual(set.filters(for: site), []) }
        }
        XCTAssertNil(failure(try file(site: "facebook")))
        for bad in ["", "face book", "a{b", "a\"]", "1a", String(repeating: "a", count: 65)] {
            XCTAssertEqual(failure(try both(bad, known)), .unknownSite(bad))
        }
        // The known sites are still checked.
        let broken: Object = ["format": 1, "version": 1, "sites": ["facebook": known, "x": ["filters": [entry], "routes": [], "rules": [with(css, ["css": ["body"]])]]]]
        XCTAssertNotNil(failure(try JSONSerialization.data(withJSONObject: broken)))
    }

    func testTexts() throws {
        for key in ["title", "detail"] {
            XCTAssertNil(try failure(entry: [key: ["en": "Ads 👨‍👩‍👧", "pt-BR": "b", "zh-Hant": "c"]]))
            XCTAssertEqual(try failure(entry: [key: ["es": "a"]]), .badText("\(key).en", in: "t.f"))
            for bad in ["", "  ", "a\nb", "a\u{0}", "a\u{202E}b", "a\u{2028}b"] {
                XCTAssertEqual(try failure(entry: [key: ["en": bad]]), .badText("\(key).en", in: "t.f"))
            }
            for language in ["", "e", "EN", "english", "en_US", "en-"] {
                XCTAssertEqual(try failure(entry: [key: ["en": "a", language: "b"]]), .badText("\(key).\(language)", in: "t.f"))
            }
        }
        for bad in ["", " ", "a\tb"] { XCTAssertEqual(try failure(dom: ["text": ["Ad", bad]]), .badText("text", in: "t.dom")) }
    }

    // MARK: Rule shape

    func testRuleShape() throws {
        XCTAssertEqual(try failure(css: ["css": nil]), .emptyRule("t.css"))
        XCTAssertEqual(try failure(css: ["css": [String]()]), .emptyRule("t.css"))
        XCTAssertEqual(try failure(css: ["css": nil, "curtain": ["main section"]]), .emptyRule("t.css"))
        XCTAssertEqual(try failure(dom: ["up": nil]), .missingUp("t.dom"))
        XCTAssertEqual(try failure(css: ["text": ["Ad"]]), .needsMatch("text", in: "t.css"))
        XCTAssertEqual(try failure(css: ["unless": "nav"]), .needsMatch("unless", in: "t.css"))
        XCTAssertEqual(try failure(css: ["maxArticles": 1]), .needsMatch("maxArticles", in: "t.css"))
        for n in [0, 20] { XCTAssertNil(try failure(dom: ["maxArticles": n])) }
        for n in [-1, 21] { XCTAssertEqual(try failure(dom: ["maxArticles": n]), .badMaxArticles(n, in: "t.dom")) }
    }

    /// A rule for a later engine may have a shape this one does not know, but no looser selectors or names.
    func testRulesOfALaterEngine() throws {
        for later: [String: Any?] in [["css": nil, "remove": ".a"], ["css": nil, "engine": 2], ["css": nil, "behavior": "later"]] {
            let data = try file(rules: [with(css, later), dom])
            XCTAssertEqual(FilterSet(file: try FilterValidator.validate(data)).rules(for: .x).map(\.id), ["t.dom"])
        }
        XCTAssertEqual(try failure(css: ["engine": 2, "css": ["body"]]), .unsafeSelector("body", in: "t.css"))
        XCTAssertEqual(try failure(css: ["engine": 2, "filter": "no"]), .unknownFilter("no", in: "t.css"))
    }

    func testBehaviorsRunOnlyWhereTheyDoToday() throws {
        func prefer(_ on: Any, _ site: String = "x") throws -> Failure? { try failure(css: ["css": nil, "behavior": "preferFollowing", "on": on], site: site) }
        XCTAssertNil(try prefer(["home"]))
        XCTAssertEqual(try prefer(["home"], "instagram"), .behaviorNotAllowed("preferFollowing", in: "t.css"))
        for on: Any in ["*", [String](), ["profile"], ["home", "profile"], ["home", "home"]] {
            XCTAssertEqual(try prefer(on), .behaviorNotAllowed("preferFollowing", in: "t.css"))
        }
        func pin(_ on: Any) throws -> Failure? { try failure(css: ["css": nil, "behavior": "pinPager", "on": on]) }
        for on in [["reel"], ["media"], ["media", "reel"]] { XCTAssertNil(try pin(on)) }
        for on: Any in ["*", [String](), ["home"], ["reel", "home"]] {
            XCTAssertEqual(try pin(on), .behaviorNotAllowed("pinPager", in: "t.css"))
        }
        // It restyles and clicks, so it is held to the one page it was written for.
        func landing(_ on: Any, _ site: String = "instagram") throws -> Failure? { try failure(css: ["css": nil, "behavior": "landing", "on": on], site: site) }
        XCTAssertNil(try landing(["home"]))
        XCTAssertEqual(try landing(["home"], "x"), .behaviorNotAllowed("landing", in: "t.css"))
        for on: Any in ["*", [String](), ["profile"], ["home", "profile"]] {
            XCTAssertEqual(try landing(on), .behaviorNotAllowed("landing", in: "t.css"))
        }
        // It taps, so it is held to stories.
        func skip(_ on: Any, _ site: String = "instagram") throws -> Failure? { try failure(css: ["css": nil, "behavior": "skipStoryAds", "on": on], site: site) }
        XCTAssertNil(try skip(["stories"]))
        XCTAssertEqual(try skip(["stories"], "x"), .behaviorNotAllowed("skipStoryAds", in: "t.css"))
        for on: Any in ["*", [String](), ["home"], ["home", "stories"]] {
            XCTAssertEqual(try skip(on), .behaviorNotAllowed("skipStoryAds", in: "t.css"))
        }
        // It only mutes, so it may run anywhere a rule may.
        XCTAssertNil(try failure(css: ["css": nil, "behavior": "quietVideos", "on": "*"]))
    }

    // MARK: Selectors

    /// Outside the syntax, for any key.
    private let unreadable = [
        "a{}", "a}b", "a;b", "@media", #"a\3a b"#, "a<b", "a\nb", "a\tb", "a/*x*/b", "a\u{7F}",
        "", " ", "a,", ",a", "a,,b", "a:is()", "a:not(b,)",
        "a[b", "a]", "a(b", "a)", "a:not(b", "a:not(b))", "a[b=\"c]", "a[b='c\"]", "a[b=c d]", "a[\"b\"]",
        "> a", "a >", "a > > b", "a + ~ b", ":not(> a)", ".1a", "[a]b", "a b!", "a%",
        "*|main", "svg|a", "a|b", "&", "& > .a", "a || b", "a::before", "div.a\u{A0}main", ".é",
        "a:matches(b)", "a:-webkit-any(main)", "a:host(b)", "a:nth-child(1 of main)", "a:unknown(b)",
        "[data-nel-r]", "[data-nel-f] > .a",
    ]
    /// Would hide the page or a region of it, whichever key they are in.
    private let pageLevel = [
        // The engine's own list.
        "html", "body", "main", "MAIN", "nav", "form", "input", "textarea", "select", "*",
        "div > main", "article, main", "main.x", "main:has(article)", "body[class]", "form[action=\"/x\"]",
        ":not(.x)", ":first-child", ":has(article)", ":is(main)", "[x]:is(main)", "div:where(main)", ":root", "html:root", "[x]:root",
        "[contenteditable]", "div[contenteditable=\"true\"]", "[ contenteditable ]",
        "[role=main]", "[role=\"main\"]", "[ role = 'MAIN' i ]", "div[role=\"main\"]",
        // Other ways to name the same things.
        "[x]:scope", "[role]", "[role^=\"ma\"]", "[role*=\"ai\"]", "[role$=\"in\"]", "[role~=\"main\"]", "[role|=\"main\"]",
        "[x]:not(:not(main))", "[x]:not(:not([role=\"main\"]))", "div.x:has(main)", "[data-x]:has([role=\"main\"])", "section.x:has(:is(main))",
        // Direct children of a page-level container.
        "main > div", "body > *", "body > div", "[role=\"main\"] > section", "html > div", "main>div", "body > .x", "main > [data-x]",
        "main > div:has(a[href=\"/x\"])", "article, main > div", "main.x > div", "main:has(article) > div", "div[role=\"main\"] > div",
        ":is(main) > div", ":where(main, .a) > div", ":root > div", ":scope > .x", "* > .x", ":not(.a) > .x", ":first-child > .x", "[class] > .x",
        "[role] > .x", ".a:not(:not(main)) > .x", "body main > div",
        // Through elements that say nothing.
        "main > div > div", "main > section > .x", "body > div > div > div.x", "main > div + div", "main > .a ~ .b", "main > .a + div > .x",
        "main + div", "main ~ .x", ".a > main ~ .x",
    ]
    /// Style rules only: `up` and `curtain` may be this general.
    private let bareInCSS = [
        "div", "section", "span", "main div", "main section", "body div", "div:has(article)", "section:not(.x)", "div:first-child",
        "div[class]", "div[id]", "[class]", "[style]", "x-app", "[data-x] div", "div, .x",
    ]
    private let fine = [
        ".x", "#x", "article", "a", "li", "main a[href=\"/x\"]", "main .x", "main article > div.x", "main > article[data-x] > .y", "main .x > .y",
        "[data-x]", "[aria-label=\"Close\"]", "[role=\"dialog\"]", "[role='progressbar' i]", "div[data-x]", "div.x:has(article)",
        "[role=\"tablist\"] > .x", ".x > div > .y", ".x + .y", ".x:not(main)", ".x:not(:has(main, nav))", "a:not(main *)", "article:has(> a)", "article:has(+ .x)",
        "a:nth-child(2n + 1)", "a:nth-child(odd)", "a:nth-of-type(3)", "span:lang(es).x", "a:not([href=\"/a,b)\"])", "[data-x=\"é > main\"]",
    ]

    func testSelectorsOutsideTheSyntax() throws {
        for s in unreadable {
            for key in ["css", "curtain"] { XCTAssertEqual(try failure(css: [key: ["article", s]]), .badSelector(s, in: "t.css"), "\(key) \(s)") }
            for key in ["match", "up", "unless"] { XCTAssertEqual(try failure(dom: [key: s]), .badSelector(s, in: "t.dom"), "\(key) \(s)") }
        }
    }

    func testPageLevelSelectors() throws {
        for s in pageLevel {
            for key in ["css", "curtain"] { XCTAssertEqual(try failure(css: [key: ["article", s]]), .unsafeSelector(s, in: "t.css"), "\(key) \(s)") }
            XCTAssertEqual(try failure(dom: ["up": s]), .unsafeSelector(s, in: "t.dom"), s)
            // These two hide nothing themselves.
            for key in ["match", "unless"] { XCTAssertNil(try failure(dom: [key: s]), "\(key) \(s)") }
        }
        for s in bareInCSS {
            XCTAssertEqual(try failure(css: ["css": [s]]), .unsafeSelector(s, in: "t.css"), s)
            XCTAssertNil(try failure(css: ["curtain": [s]]), s)
            XCTAssertNil(try failure(dom: ["up": s]), s)
        }
    }

    func testAcceptedSelectors() throws {
        for s in fine {
            for key in ["css", "curtain"] { XCTAssertNil(try failure(css: [key: [s]]), "\(key) \(s)") }
            for key in ["match", "up", "unless"] { XCTAssertNil(try failure(dom: [key: s]), "\(key) \(s)") }
        }
        var count = 0
        for rule in try bundledFile().1.sites.values.flatMap(\.rules) {
            for s in rule.css ?? [] { XCTAssertNil(try failure(css: ["css": [s]]), s); count += 1 }
            for s in rule.curtain ?? [] { XCTAssertNil(try failure(css: ["curtain": [s]]), s); count += 1 }
            for (key, s) in [("match", rule.match), ("up", rule.up), ("unless", rule.unless)] {
                if let s { XCTAssertNil(try failure(dom: [key: s]), s); count += 1 }
            }
        }
        XCTAssertGreaterThan(count, 25)
    }

    // MARK: Routes

    func testRedirects() throws {
        let pattern = "^/a/([a-z]+)/?$"
        for good in ["/", "/home", "/ok?variant=following", "/reel/$1/", "/a/b.c/~d", "/search?q=$1&f=user"] {
            XCTAssertNil(try failure(route: ["redirect": good]), good)
        }
        for bad in ["", "home", "//evil.example/x", "///evil.example", "https://evil.example", "https:/evil.example", "javascript:alert(1)", "/\\evil.example", "\\\\evil.example",
                    "/a//b", "/a/../b", "/./a", "/%2e%2e/a", "/a\nb", "/a b", "/a#b", "/é", "?a=b",
                    "/$1", "/$1/", "/a$1", "/a/x$1", "/a/$2", "/a?b=$2", "/a?b?c", "/a@evil.example",
                    // Signing out, or into the pages no rule may touch.
                    "/logout", "/login", "/account/access", "/settings/account", "/messages", "/i/flow/login", "/i/jf/onboarding/web", "/i/$1"] {
            XCTAssertEqual(try failure(route: ["redirect": bad]), .badRedirect(bad, in: pattern), bad)
        }
        XCTAssertEqual(failure(try file(site: "instagram", routes: [with(route, ["redirect": "/accounts/logout/"])])), .badRedirect("/accounts/logout/", in: pattern))
        XCTAssertEqual(try failure(route: ["pattern": "^/a", "pinGroup": nil]), .badRedirect("/b/$1/", in: "^/a"), "no capture to use")
    }

    func testPinsAndQueryNames() throws {
        for n in [-1, 0, 2, 10] { XCTAssertEqual(try failure(route: ["pinGroup": n]), .badPinGroup(n, in: "^/a/([a-z]+)/?$")) }
        XCTAssertEqual(try failure(route: ["pattern": "^/(?:a)", "redirect": nil]), .badPinGroup(1, in: "^/(?:a)"))
        XCTAssertNil(try failure(route: ["unlessQuery": "variant"]))
        for bad in ["", "a b", "a=b", "é", String(repeating: "a", count: 41)] {
            XCTAssertEqual(try failure(route: ["unlessQuery": bad]), .badQueryName(bad, in: "^/a/([a-z]+)/?$"))
        }
    }

    func testPatterns() throws {
        func result(_ pattern: String) throws -> Failure? { try failure(route: ["pattern": pattern, "pinGroup": nil, "redirect": nil]) }
        for good in ["^/", "^/$", "^/a", #"^/\d+"#, "^/a.*", "^/[^/]+/x/.+$", "^/a(/|$)", "^/a(?!/b)(/|$)", "^/a(?=/)", "^/(?:a|b)?/c", "^/a{2,5}$", "^/a+?/b*$",
                     #"^/a\.b\-c"#, #"^/[\w.-]+/[^\d/]+/"#, "^/([a-z]+)/([a-z]+)/([a-z]+)$", "^/[-a]", "^/[a-]"] {
            XCTAssertNil(try result(good), good)
        }
        for bad in [
            "", "/a", "a", "^a", "^\\/a", "(?i)^/a", "^/a|b", "^/a|^/b",
            // Catastrophic, or not provably cheap.
            "^/(a+)+$", "^/(a*)*$", "^/(?:a+)+$", "^/((a+))+$", "^/(a|a)*$", "^/(a|aa)+$", "^/(a{1,9}){1,9}$", "^/(a{2,})*", "^/(ab)+",
            "^/.*.*x", "^/a+a+$", "^/[a-z]+[a-z0-9]*$", #"^/\w+\d+$"#, "^/.*/.*x", "^/[^/]+/?[a-z]+$", "^/(a+|b)c?a+$", "^/(?=.*a)(?=.*b)",
            "^/" + String(repeating: "a?", count: 30), "^/" + String(repeating: "(a|a)", count: 20), "^/a{0,60}a{0,60}x", "^/a{101}", "^/a{1,101}",
            // Syntax.
            #"^/(a)\1"#, #"^/(?<n>a)\k<n>"#, "^/(?<=a)b", "^/(?<!a)b", "^/(?>a+)", "^/a++", "^/a*+", "^/a?+", "^/a{1,2}+", "^/a**", "^/(?i)a", "^/(?i:a)", "^/(?#x)",
            #"^/\p{L}"#, #"^/\x61"#, #"^/\u0061"#, #"^/\Qa\E"#, #"^/\ba"#, "^/a^b", "^/(?=a)*", "^/$*",
            "^/(", "^/(a", "^/a)", "^/[", "^/[]", "^/[a", "^/[]a]", "^/[^]", "^/a{", "^/a{,2}", "^/a{2,1}", "^/a}", "^/a]", "^/*a|", "^/+*", "^/\\",
            "^/[[a]]", "^/[a&&b]", "^/[a--b]", "^/[z-a]", #"^/[a-\d]"#, "^/[a-c-e]", "^/é", "^/a b", "^/a\n",
        ] {
            XCTAssertEqual(try result(bad), .badPattern(bad), bad)
        }
        for route in try bundledFile().1.sites.values.flatMap(\.routes) { XCTAssertNil(try result(route.pattern), route.pattern) }
    }

    /// The slowest patterns that pass, on addresses made for them.
    func testAcceptedPatternsAreFast() throws {
        let long = String(repeating: "a", count: 20_000)
        for pattern in ["^/[^/]+/[^/]+/.*x$", "^/(a|a)(a|a)(a|a)(a|a)(a|a)(a|a)(a|a)(a|a)(a|a)(a|a)b", "^/a?a?a?a?a?a?a?a?a?.*b", "^/a{0,30}a{0,30}.*b"] {
            XCTAssertNil(try failure(route: ["pattern": pattern, "pinGroup": nil, "redirect": nil]), pattern)
            let regex = try NSRegularExpression(pattern: pattern)
            let clock = ContinuousClock()
            let time = clock.measure {
                for path in ["/" + long, "/a/a/" + long] { _ = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) }
            }
            XCTAssertLessThan(time, .seconds(3), pattern)
        }
    }

    // MARK: Protected routes

    /// X's unknown /i pages stay without filters whatever the file says; the ones it may classify are its own.
    func testHostileRoutesCannotReachUnknownXPages() throws {
        let hostile = FilterSet(file: try FilterValidator.validate(file(routes: [
            ["pattern": "^/i/", "cls": "home", "blockedBy": "t.f", "redirect": "/b"], ["pattern": "^/", "cls": "home"]])))
        let policy = NavigationPolicy(site: .x, enabled: [FilterID(rawValue: "t.f")], filters: hostile)
        func url(_ path: String) -> URL { URL(string: "https://x.com" + path)! }
        for (path, cls) in [("/i/jf/onboarding/web", RouteClass.other), ("/i/anything", .other), ("/i", .other), ("/i/", .other), ("/i/bookmarksx", .other),
                            ("/i/videos", .other), ("/i/flow/login", .auth), ("/i/oauth2/x", .auth), ("/i/chat", .dm)] {
            XCTAssertEqual(policy.classify(url(path)), cls, path)
            XCTAssertFalse(policy.isBlocked(url(path)), path)
        }
        for path in ["/i/bookmarks", "/i/lists/1", "/i/communities/1", "/i/user/1", "/i/trends", "/i/videos/123", "/i/video/123", "/i/status/12"] {
            XCTAssertEqual(policy.classify(url(path)), .home, path)
        }
    }

    /// The floor's lookahead has to name every /i page the bundled file classifies, or that row is dead.
    func testEveryBundledRowUnderIIsReachable() throws {
        let floor = FilterSet.bundled.routes(for: .x).filter { [.auth, .settings, .dm, .other].contains($0.cls) }
        for path in ["/i/bookmarks", "/i/lists/1", "/i/communities/1", "/i/user/1", "/i/trends", "/i/trends/1", "/i/videos/123", "/i/video/123"] {
            XCTAssertFalse(floor.contains { path.range(of: $0.pattern, options: .regularExpression) != nil }, path)
        }
    }

    func testFailuresReadAsOneLine() {
        XCTAssertEqual("\(Failure.badSelector("a\nb", in: "t"))", "t: selector not allowed: a b")
        XCTAssertLessThanOrEqual("\(Failure.badID(String(repeating: "a", count: 9999)))".count, 500)
    }
}
