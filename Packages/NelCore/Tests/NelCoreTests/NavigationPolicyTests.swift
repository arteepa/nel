import JavaScriptCore
import XCTest
@testable import NelCore

final class NavigationPolicyTests: XCTestCase {
    private func policy(_ site: Site, off: Set<FilterID> = []) -> NavigationPolicy {
        NavigationPolicy(site: site, enabled: Set(FilterSet.bundled.filters(for: site).map(\.id)).subtracting(off))
    }

    private func url(_ s: String) -> URL { URL(string: s)! }

    private func url(_ site: Site, _ path: String) -> URL {
        url("https://" + site.homeURL.host()! + path)
    }

    private func request(_ s: String, main: Bool = true, tap: Bool = false, new: Bool = false, from: String? = nil) -> NavRequest {
        NavRequest(url: url(s), isMainFrame: main, isUserTap: tap, opensNewWindow: new, currentURL: from.map(url))
    }

    func testRouteCases() {
        for site in Site.allCases {
            let cases = RouteCase.all(for: site)
            XCTAssertGreaterThanOrEqual(cases.count, 40)
            print("route cases, \(site.rawValue): \(cases.count)")
            let on = policy(site), off = NavigationPolicy(site: site, enabled: [])
            for c in cases {
                let u = url(site, c.path), r = NavRequest(url: u, isMainFrame: true, isUserTap: false, opensNewWindow: false, currentURL: nil)
                XCTAssertEqual(on.classify(u), c.cls, c.path)
                XCTAssertEqual(on.pinKey(for: u), c.pin, c.path)
                let decision = on.decide(r), sameDocument = on.decideSameDocument(from: nil, to: u)
                switch c.outcome {
                case .allow:
                    XCTAssertEqual(decision, .allow, c.path)
                    XCTAssertEqual(sameDocument, .allow, c.path)
                    XCTAssertFalse(on.isBlocked(u), c.path)
                case .block:
                    XCTAssertEqual(decision, .redirect(site.homeURL), c.path)
                    XCTAssertEqual(sameDocument, .redirect(site.homeURL), c.path)
                    XCTAssertTrue(on.isBlocked(u), c.path)
                case .rewrite(let target):
                    XCTAssertEqual(decision, .redirect(url(site, target)), c.path)
                    XCTAssertEqual(sameDocument, .allow, "rewrites never run on same-document changes: \(c.path)")
                    XCTAssertFalse(on.isBlocked(u), c.path)
                }
                // With every filter off nothing is blocked, rewritten or pinned; classes stay the same.
                XCTAssertEqual(off.classify(u), c.cls, c.path)
                XCTAssertEqual(off.decide(r), .allow, c.path)
                XCTAssertNil(off.pinKey(for: u), c.path)
            }
        }
    }

    func testEveryRuleIsCoveredAndJavaScriptAgrees() throws {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("""
        function firstMatch(patterns, path) { return patterns.findIndex(p => new RegExp(p).test(path)); }
        """)
        let firstMatch = try XCTUnwrap(js.objectForKeyedSubscript("firstMatch"))
        for site in Site.allCases {
            let table = FilterSet.bundled.routes(for: site)
            var used = Set<Int>()
            for c in RouteCase.all(for: site) {
                let path = String(c.path.prefix { $0 != "?" })
                let i = Int(firstMatch.call(withArguments: [table.map(\.pattern), path.isEmpty ? "/" : path]).toInt32())
                XCTAssertEqual(i < 0 ? .other : table[i].cls, c.cls, c.path)
                used.insert(i)
            }
            XCTAssertNil(js.exception)
            XCTAssertEqual(used.subtracting([-1]), Set(table.indices), "uncovered rule for \(site)")
        }
    }

    func testSingleFilterOffOnlyFreesItsRoute() {
        XCTAssertEqual(policy(.x, off: [.xExplore]).decide(request("https://x.com/i/trends")), .allow)
        XCTAssertNil(policy(.x, off: [.xImmersive]).pinKey(for: url("https://x.com/a/status/1/video/1")))
        XCTAssertNil(policy(.tiktok, off: [.ttOneVideo]).pinKey(for: url("https://www.tiktok.com/@a/video/1")))
        for (filter, freed, still) in [(FilterID.ttForYou, ["/", "/foryou", "/friends"], ["/explore", "/live"]),
                                       (.ttExplore, ["/explore", "/discover", "/shop"], ["/", "/live"]), (.ttLive, ["/live"], ["/foryou", "/explore"])] {
            let p = policy(.tiktok, off: [filter])
            for path in freed { XCTAssertEqual(p.decide(request("https://www.tiktok.com" + path)), .allow, "\(filter) \(path)") }
            for path in still { XCTAssertEqual(p.decide(request("https://www.tiktok.com" + path)), .redirect(Site.tiktok.homeURL), "\(filter) \(path)") }
        }
        let ig = policy(.instagram, off: [.igReels])
        XCTAssertEqual(ig.decide(request("https://www.instagram.com/reels/")), .allow)
        XCTAssertEqual(ig.decide(request("https://www.instagram.com/reels/abc/")), .allow)
        XCTAssertEqual(ig.decide(request("https://www.instagram.com/")), .redirect(url("https://www.instagram.com/?variant=following")))
    }

    func testSchemes() {
        for s in ["instagram://user?username=a", "twitter://post", "itms-apps://apps.apple.com/app/id1", "intent://x", "mailto:a@b.c", "javascript:void(0)"] {
            XCTAssertEqual(policy(.instagram).decide(request(s, tap: true)), .cancel, s)
            XCTAssertEqual(policy(.x).decide(request(s, main: false)), .cancel, s)
        }
        for s in ["about:blank", "blob:https://x.com/1", "data:text/html,a"] {
            XCTAssertEqual(policy(.x).decide(request(s)), .allow, s)
            XCTAssertEqual(policy(.x).decide(request(s, new: true)), .cancel, s)
        }
    }

    func testSubframesAreLeftAlone() {
        for s in ["https://challenge.example.com/", "https://accounts.google.com/gsi", "https://www.instagram.com/reels/"] {
            XCTAssertEqual(policy(.instagram).decide(request(s, main: false)), .allow, s)
        }
    }

    func testStoresAndSignInProviders() {
        for s in ["https://apps.apple.com/app/id1", "https://itunes.apple.com/app/id1", "https://play.google.com/store"] {
            XCTAssertEqual(policy(.x).decide(request(s, tap: true, new: true)), .cancel, s)
        }
        for s in ["https://accounts.google.com/o/oauth2", "https://appleid.apple.com/auth"] {
            XCTAssertEqual(policy(.x).decide(request(s, new: true)), .notice("sso"), s)
        }
    }

    func testFacebookLogin() {
        let s = "https://www.facebook.com/login.php"
        XCTAssertEqual(policy(.instagram).decide(request(s)), .allow)
        XCTAssertEqual(policy(.instagram).decide(request(s, new: true)), .reloadInPlace(url(s)))
        XCTAssertEqual(policy(.x).decide(request(s, tap: true)), .openExternally(url(s)))
        // Another host's paths are not this site's routes.
        let reels = url("https://www.facebook.com/reels/")
        XCTAssertEqual(policy(.instagram).classify(reels), .other)
        XCTAssertFalse(policy(.instagram).isBlocked(reels))
        XCTAssertEqual(policy(.instagram).decideSameDocument(from: nil, to: reels), .allow)
    }

    func testOwnHosts() {
        let p = policy(.x), post = "https://x.com/a/status/1"
        XCTAssertEqual(p.decide(request(post, tap: true, from: "https://x.com/home")), .allow)
        XCTAssertEqual(p.decide(request("https://twitter.com/a/status/1", tap: true, from: "https://x.com/home")), .reloadInPlace(url(post)))
        XCTAssertEqual(p.decide(request("http://x.com/a/status/1", tap: true, from: "https://x.com/home")), .reloadInPlace(url(post)))
        XCTAssertEqual(p.decide(request("https://twitter.com/a/status/1")), .allow)
        XCTAssertEqual(p.decide(request(post, main: false, new: true, from: "https://x.com/home")), .reloadInPlace(url(post)))
        XCTAssertEqual(p.decide(request("https://mobile.twitter.com/i/trends")), .redirect(Site.x.homeURL))
        XCTAssertEqual(p.decide(request("https://X.com/i/trends", new: true)), .redirect(Site.x.homeURL))
        XCTAssertEqual(policy(.tiktok).decide(request("https://m.tiktok.com/foryou")), .redirect(Site.tiktok.homeURL))
        XCTAssertEqual(policy(.tiktok).decide(request("https://tiktok.com/@a", tap: true, from: "https://www.tiktok.com/following")), .reloadInPlace(url("https://www.tiktok.com/@a")))
        XCTAssertEqual(policy(.instagram).decide(request("https://instagram.com/reels/abc")), .redirect(url("https://www.instagram.com/reel/abc/")))
    }

    func testOtherSiteAndExternalLinks() {
        XCTAssertEqual(policy(.x).decide(request("https://instagram.com/a/", tap: true)), .switchSite(.instagram, url("https://www.instagram.com/a/")))
        XCTAssertEqual(policy(.instagram).decide(request("https://twitter.com/a", tap: true)), .switchSite(.x, url("https://x.com/a")))
        let video = "https://www.tiktok.com/@a/video/1"
        for s in [video, "https://tiktok.com/@a/video/1", "https://m.tiktok.com/@a/video/1"] {
            XCTAssertEqual(policy(.instagram).decide(request(s, tap: true)), .switchSite(.tiktok, url(video)), s)
        }
        XCTAssertEqual(policy(.tiktok).decide(request("https://instagram.com/a/", tap: true)), .switchSite(.instagram, url("https://www.instagram.com/a/")))
        for s in ["https://example.com/a?b=c", "https://t.co/a", "https://x.com.evil.example/home"] {
            XCTAssertEqual(policy(.x).decide(request(s, tap: true)), .openExternally(url(s)))
            XCTAssertEqual(policy(.x).decide(request(s, new: true)), .openExternally(url(s)))
            XCTAssertEqual(policy(.x).decide(request(s)), .cancel)
        }
    }

    func testRedirectToCurrentPage() {
        // Blocked: stay on home instead of loading the blocked page.
        XCTAssertEqual(policy(.x).decide(request("https://x.com/i/trends", tap: true, from: "https://x.com/home")), .cancel)
        // TikTok's Home button leads to For You, tapped while on Following.
        XCTAssertEqual(Site.tiktok.homeURL, url("https://www.tiktok.com/following"))
        XCTAssertEqual(policy(.tiktok).decide(request("https://www.tiktok.com/", tap: true, from: "https://www.tiktok.com/following")), .cancel)
        XCTAssertEqual(policy(.tiktok).decide(request("https://www.tiktok.com/", tap: true, from: "https://www.tiktok.com/@a")), .redirect(Site.tiktok.homeURL))
        // Rewritten: keep rewriting, so Home always means Following. RedirectLimiter breaks real loops.
        let following = "https://www.instagram.com/?variant=following"
        XCTAssertEqual(policy(.instagram).decide(request("https://www.instagram.com/", from: following)), .redirect(url(following)))
        XCTAssertEqual(policy(.instagram).decide(request(following, from: following)), .allow)
    }

    func testPins() {
        let ig = policy(.instagram), x = policy(.x)
        let a = url("https://www.instagram.com/reel/A/"), b = url("https://www.instagram.com/reels/B/")
        XCTAssertEqual(ig.decideSameDocument(from: a, to: b), .reloadInPlace(a))
        XCTAssertEqual(ig.decideSameDocument(from: a, to: url("https://www.instagram.com/reels/A/")), .allow)
        XCTAssertEqual(ig.decideSameDocument(from: a, to: url("https://www.instagram.com/someone/")), .allow)
        XCTAssertEqual(ig.decideSameDocument(from: url("https://www.instagram.com/direct/t/1/"), to: b), .allow)
        XCTAssertEqual(ig.decideSameDocument(from: a, to: url("https://www.instagram.com/reels/")), .redirect(Site.instagram.homeURL))
        XCTAssertEqual(policy(.instagram, off: [.igReels]).decideSameDocument(from: a, to: b), .allow)
        let v1 = url("https://x.com/a/status/1/video/1"), v2 = url("https://x.com/b/status/2/video/1")
        XCTAssertEqual(x.decideSameDocument(from: v1, to: v2), .reloadInPlace(v1))
        XCTAssertEqual(x.decideSameDocument(from: v1, to: url("https://x.com/a/status/1/video/2")), .allow)
        XCTAssertEqual(policy(.x, off: [.xImmersive]).decideSameDocument(from: v1, to: v2), .allow)
    }

    func testTikTokSameDocument() {
        let tt = policy(.tiktok), following = Site.tiktok.homeURL
        for path in ["/foryou", "/", "/discover", "/live"] {
            XCTAssertEqual(tt.decideSameDocument(from: following, to: url(.tiktok, path)), .redirect(following), path)
        }
        XCTAssertEqual(policy(.tiktok, off: [.ttForYou]).decideSameDocument(from: following, to: url(.tiktok, "/foryou")), .allow)

        let v1 = url(.tiktok, "/@a/video/1"), v2 = url(.tiktok, "/@a/video/2")
        XCTAssertEqual(tt.decideSameDocument(from: v1, to: v2), .reloadInPlace(v1))
        XCTAssertEqual(tt.decideSameDocument(from: v1, to: url(.tiktok, "/@b/photo/2")), .reloadInPlace(v1))
        XCTAssertEqual(tt.decideSameDocument(from: v1, to: url(.tiktok, "/@a/video/1?lang=es")), .allow)
        XCTAssertEqual(tt.decideSameDocument(from: v1, to: url(.tiktok, "/@a")), .allow)
        XCTAssertEqual(tt.decideSameDocument(from: url(.tiktok, "/@a"), to: v2), .allow)
        XCTAssertEqual(policy(.tiktok, off: [.ttOneVideo]).decideSameDocument(from: v1, to: v2), .allow)
    }

    func testRedirectLimiter() {
        var limiter = RedirectLimiter()
        let a = url("https://x.com/home"), b = url("https://x.com/b"), t = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(limiter.shouldApply(a, now: t))
        XCTAssertTrue(limiter.shouldApply(a, now: t + 4))
        XCTAssertFalse(limiter.shouldApply(a, now: t + 5))
        XCTAssertTrue(limiter.shouldApply(b, now: t + 5))
        XCTAssertFalse(limiter.shouldApply(a, now: t + 9.9))
        XCTAssertTrue(limiter.shouldApply(a, now: t + 10), "refusals are not counted, so the first slot has expired")
        XCTAssertFalse(limiter.shouldApply(a, now: t + 11))
    }
}
