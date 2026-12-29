import Foundation
import Testing
import WebKit
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct EngineSafetyTests {
    static let ig = "https://www.instagram.com"
    static let x = "https://x.com"
    static let tt = "https://www.tiktok.com"

    // MARK: Pages that must not change

    static let protectedPages: [(String, String)] = [
        ("ig-login", "\(ig)/accounts/login/"), ("ig-login", "\(ig)/challenge/action/"), ("ig-login", "\(ig)/accounts/edit/"),
        ("ig-dm", "\(ig)/direct/t/1/"), ("ig-dm", "\(ig)/direct/inbox/"),
        ("x-login", "\(x)/i/flow/login"), ("x-login", "\(x)/login"), ("x-login", "\(x)/settings/account"), ("x-login", "\(x)/"),
        ("x-dm", "\(x)/messages/1-2"), ("x-dm", "\(x)/i/chat/1"),
        ("tt-feed", "\(tt)/login"), ("tt-feed", "\(tt)/setting"), ("tt-feed", "\(tt)/inbox"), ("tt-feed", "\(tt)/messages"),
        ("tt-video", "\(tt)/passport/web/x"), ("tt-search", "\(tt)/signup"), ("tt-profile", "\(tt)/inbox"),
    ]
    static let ordinaryPages: [(String, String)] = [
        ("ig-login", "\(ig)/"), ("ig-dm", "\(ig)/"), ("x-login", "\(x)/home"), ("x-dm", "\(x)/home"),
        ("tt-feed", "\(tt)/following"),
    ]

    @Test(arguments: protectedPages)
    func protectedPagesAreUnchanged(fixture: String, url: String) async throws {
        let plain = try await Page(fixture, at: url, script: false)
        let filtered = try await Page(fixture, at: url)
        #expect(await filtered.eventually { filtered.messages.count >= 2 }, "the engine must be running")
        // Late content goes through the mutation path as well.
        let late = "const d = document.createElement('div'); d.innerHTML = document.querySelector('main, #app').innerHTML; document.body.append(d)"
        try await plain.run(late)
        try await filtered.run(late)
        try await filtered.pause(0.8)
        let expected = try await plain.snapshot()
        #expect(expected.count > 1000)
        #expect(try await filtered.snapshot() == expected)
        #expect(filtered.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    /// Keeps the test above honest: the same bait does change on an ordinary page.
    @Test(arguments: ordinaryPages)
    func baitIsLiveElsewhere(fixture: String, url: String) async throws {
        let plain = try await Page(fixture, at: url, script: false)
        let filtered = try await Page(fixture, at: url)
        try await filtered.expect(hidden: [fixture.hasPrefix("tt-") ? "tab-discover" : fixture.hasPrefix("x-") ? "promoted" : "bait-tab"])
        #expect(try await filtered.snapshot() != plain.snapshot())
    }

    @Test func navigatingIntoMessagesRestoresHiddenElements() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.expect(hidden: ["accounts", "banner", "tab-reels", "reel-unit"])
        try await page.run("history.pushState({}, '', '/direct/inbox/')")
        #expect(await page.eventually { try await page.isVisible("accounts") })
        try await page.expect(visible: ["banner", "tab-reels", "reel-unit"])
    }

    // MARK: Rule failures

    @Test func invalidSelectorDropsOnlyItself() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/", extraRules: """
        [{ id: 't.bad', filter: 'ig.nags', on: '*', css: ['a[[', '#post-quote'] },
         { id: 't.badMatch', filter: 'ig.nags', on: '*', match: 'a[[', up: 'article' },
         { id: 't.good', filter: 'ig.nags', on: '*', css: ['#post-link'] }]
        """)
        try await page.expect(hidden: ["post-quote", "post-link", "tab-reels", "accounts"], visible: ["post"])
        try await page.run("document.body.append(document.createElement('p'))")
        #expect(await page.eventually { page.messages.contains(.tripped(path: "/", reason: "ruleError", rule: "t.badMatch")) })
        #expect(page.messages.contains(.tripped(path: "/", reason: "ruleError", rule: "t.bad")))
    }

    @Test func rulesNamingPageStructureAreRejected() async throws {
        let selectors = ["main", "div, main", "#feed > *", "[role='main']", "body", "nav", "form.a", ":root",
                         "section [contenteditable]", ":is(main)", "main:has(article)", ":has(> article)"]
        let rules = selectors.enumerated().map { i, selector in """
            { id: 't.css\(i)', filter: 'ig.nags', on: '*', css: ["\(selector)"] },
            { id: 't.up\(i)', filter: 'ig.nags', on: '*', match: '#post a', up: "\(selector)" }
            """ }
        let page = try await Page("ig-home", at: Self.ig + "/", extraRules: "[\(rules.joined(separator: ","))]")
        try await page.expect(hidden: ["tab-reels"], visible: ["main", "nav", "post"])
        for (i, selector) in selectors.enumerated() {
            for id in ["t.css\(i)", "t.up\(i)"] {
                #expect(page.messages.contains(.tripped(path: "/", reason: "ruleError", rule: id)), "\(selector)")
            }
        }
    }

    @Test(arguments: [
        ("#post a", "#main"),       // is main
        ("#tab-dm", "#nav"),        // is nav
        ("#post a", "#feed"),       // more than three articles
        ("#probe a", "#probe"),     // contains a form control
    ])
    func guardRefusesLargeOrInteractiveAncestors(match: String, up: String) async throws {
        let setup = """
        addEventListener('DOMContentLoaded', () => { const p = document.createElement('div'); p.id = 'probe';
          p.innerHTML = '<a href="/x/">x</a><input>'; document.body.append(p); })
        """
        let page = try await Page("ig-home", at: Self.ig + "/", extraRules: """
        [{ id: 't.guard', filter: 'ig.nags', on: '*', match: '\(match)', up: '\(up)' }]
        """, setup: setup)
        #expect(await page.eventually { page.messages.contains(.tripped(path: "/", reason: "guard", rule: "t.guard")) })
        try await page.expect(hidden: ["tab-reels"], visible: [String(up.dropFirst()), "post", "nav"])
    }

    @Test func hiddenElementThatGrowsIsShownAgain() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.expect(hidden: ["accounts"])
        try await page.run("document.getElementById('accounts').append(document.getElementById('post'))")
        #expect(await page.eventually { try await page.isVisible("accounts") })
        #expect(page.messages.contains(.tripped(path: "/", reason: "guard", rule: "ig.suggested.accounts")))
    }

    @Test func recycledElementIsShownAgain() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.expect(hidden: ["suggested-en"])
        try await page.run("document.querySelector('#suggested-en span').textContent = 'A caption'")
        #expect(await page.eventually { try await page.isVisible("suggested-en") })
        try await page.run("document.querySelector('#post span').firstChild.data = 'Suggested posts'")
        #expect(await page.eventually { try await !page.isVisible("post") })
    }

    // MARK: Watchdog and pause

    @Test func watchdogRestoresAnEmptiedPage() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/", extraRules: "[{ id: 't.all', filter: 'ig.nags', on: '*', css: ['main > div'] }]")
        try await page.expect(hidden: ["post"])
        #expect(await page.eventually(15) { page.messages.contains(.tripped(path: "/", reason: "emptyMain", rule: nil)) })
        try await page.expect(visible: ["post", "tab-reels", "reel-unit", "accounts"])
        try await page.setPaused(false)
        try await page.expect(hidden: ["post", "tab-reels"])
    }

    @Test func watchdogIgnoresPagesThatAreEmptyByThemselves() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.run("document.getElementById('feed').remove()")
        try await page.pause(5)
        #expect(!page.messages.contains(.tripped(path: "/", reason: "emptyMain", rule: nil)))
        try await page.expect(hidden: ["tab-reels"])
    }

    @Test func pauseShowsEverythingAndResumeHidesAgain() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        let hidden = ["tab-reels", "reel-unit", "accounts", "suggested-en"]
        try await page.expect(hidden: hidden)
        try await page.setPaused(true)
        try await page.expect(visible: hidden)
        try await page.setPaused(false)
        try await page.expect(hidden: hidden)
    }

    @Test func togglingIsLive() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/", enabled: [])
        let all = ["tab-reels", "reel-unit", "accounts", "suggested-es", "banner"]
        try await page.expect(visible: all)
        try await page.update([.igReels, .igSuggested])
        try await page.expect(hidden: ["tab-reels", "accounts", "suggested-es"], visible: ["reel-unit", "banner"])
        try await page.update([.igFeedReels])
        try await page.expect(hidden: ["reel-unit"], visible: ["tab-reels", "accounts", "suggested-es", "banner"])
        #expect(page.navigations.isEmpty)
    }

    // MARK: Routes

    @Test func blockedCurtainLiftsByItself() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.run("history.pushState({}, '', '/reels/?secret=1')")
        #expect(await page.eventually { page.messages.contains(.route(path: "/reels/", cls: .reelsFeed, blocked: true)) })
        #expect(await page.eventually { try await !page.isVisible("post") })
        #expect(await page.eventually(10) { page.navigations == ["/"] }, "fallback goes home once")
        #expect(await page.eventually(10) { try await page.isVisible("post") }, "curtain must lift when nobody navigates")
        // Again within 10 s: no second fallback, the curtain just lifts.
        try await page.run("history.pushState({}, '', '/reels/audio/1/')")
        #expect(await page.eventually { try await !page.isVisible("post") })
        #expect(await page.eventually(10) { try await page.isVisible("post") })
        #expect(page.navigations.count == 1)
        #expect(page.invalidBodies.isEmpty, "no query string may be sent")
    }

    @Test func turningTheFilterOffLiftsTheCurtain() async throws {
        let page = try await Page("x-status", at: Self.x + "/i/trends")
        try await page.expect(hidden: ["tweet"])
        try await page.update([])
        try await page.expect(visible: ["tweet", "tab-explore"])
        try await page.pause(2)
        #expect(page.navigations.isEmpty)
    }

    @Test func messagesFollowTheContract() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/?variant=following&token=abc#frag", debug: true)
        #expect(page.messages.first == .ready(path: "/"))
        try await page.run("history.pushState({}, '', '/friend/?q=1'); document.body.append('x')")
        #expect(await page.eventually { page.messages.contains(.route(path: "/friend/", cls: .profile, blocked: false)) })
        try await page.run("history.pushState({}, '', '/\(String(repeating: "a", count: 400))')")
        #expect(await page.eventually { page.messages.contains(.route(path: "/" + String(repeating: "a", count: 255), cls: .profile, blocked: false)) })
        #expect(page.invalidBodies.isEmpty)
    }

    @Test func statsCountOnlyWhenDebugging() async throws {
        func stats(_ page: Page) -> [[String: Int]] { page.messages.compactMap { if case .stats(let c) = $0 { c } else { nil } } }
        let quiet = try await Page("ig-home", at: Self.ig + "/")
        let page = try await Page("ig-home", at: Self.ig + "/", debug: true)
        #expect(await page.eventually(10) { stats(page).contains { $0["ig.suggested.posts"] == 2 } })
        let counts = try #require(stats(page).last)
        #expect(counts["ig.reels.tab"] == 1)
        #expect(counts["ig.feedReels.unit"] == 1)
        #expect(counts["ig.nags.app"] == 2)
        #expect(counts["ig.explore.tiles"] == nil, "only rules that apply here")
        #expect(stats(quiet).isEmpty)
    }

    @Test func survivesThePageDroppingItsState() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.run("""
        document.adoptedStyleSheets = [];
        for (const n of document.documentElement.getAttributeNames()) document.documentElement.removeAttribute(n);
        """)
        #expect(await page.eventually { try await !page.isVisible("tab-reels") })
        try await page.expect(hidden: ["accounts"], visible: ["post"])
    }

    @Test func worksUnderStrictCSP() async throws {
        let page = try await Page("strict-csp", at: Self.ig + "/")
        try await page.expect(hidden: ["tab-reels", "reel-unit"], visible: ["post", "keep"]) // #keep proves the CSP is live
    }

    @Test func nothingIsPaintedBeforeItIsHidden() async throws {
        // Reads visibility in the page's own observer, queued after the engine's, so before any paint.
        let page = try await Page("ig-home", at: Self.ig + "/")
        try await page.run("""
        window.seen = [];
        new MutationObserver(() => { const e = document.getElementById('late'); if (e) seen.push(e.checkVisibility({ visibilityProperty: true })); })
          .observe(document, { childList: true, subtree: true });
        document.getElementById('feed').insertAdjacentHTML('beforeend', '<article id="late"><span>Suggested posts</span></article>');
        """)
        #expect(await page.eventually { try await page.js("seen.length > 0") })
        #expect(try await page.js("seen.every((v) => v === false)"))
    }

    @Test(.timeLimit(.minutes(1))) func largePagesStayCheap() async throws {
        let page = try await Page("ig-home", at: Self.ig + "/")
        let cost = """
        (async () => {
          const feed = document.getElementById('feed');
          const add = async (n) => { const t = performance.now();
            for (let i = 0; i < n; i++) { const a = document.createElement('article'); a.innerHTML = '<div><span>caption</span><a href="/p/1/">x</a></div>'; feed.append(a); await 0; }
            await new Promise((r) => setTimeout(r)); return performance.now() - t; };
          await add(50); const small = await add(50);
          const bulk = '<article><div><div><span>caption</span></div></div></article>'.repeat(5000);
          feed.insertAdjacentHTML('beforeend', bulk);
          await new Promise((r) => setTimeout(r));
          return [small, await add(50)].join();
        })()
        """
        try await page.run("window.cost = ''; \(cost).then((c) => { window.cost = c })")
        #expect(await page.eventually(20) { try await page.js("cost !== ''") }) // polled, so the page stays awake
        let parts = try await page.text("cost").split(separator: ",").compactMap { Double($0) }
        try #require(parts.count == 2)
        // 50 separate batches. Rescanning the page for each one took about 400 ms when tried, against 11.
        #expect(parts[1] < 100 + 5 * parts[0], "50 appends took \(parts[0]) ms, then \(parts[1]) ms with 5000 more posts")
    }

    // MARK: Source

    @Test func scriptUsesNoForbiddenAPI() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/NelCore/Resources")
        let source = try String(contentsOf: folder.appending(path: "engine.js"), encoding: .utf8)
        for banned in ["fetch(", "XMLHttpRequest", "WebSocket", "sendBeacon", "document.cookie", "localStorage",
                       "sessionStorage", "indexedDB", "innerText", "innerHTML", "eval(", ".value;", ".value)"] {
            #expect(!source.contains(banned), "\(banned) in engine.js")
        }
        #expect(source.components(separatedBy: "textContent").count - 1 == 1)
        #expect(source.components(separatedBy: "postMessage").count - 1 == 1)
    }
}
