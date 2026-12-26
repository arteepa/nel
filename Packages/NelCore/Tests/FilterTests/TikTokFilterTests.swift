import Foundation
import Testing
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct TikTokFilterTests {
    static let tt = "https://www.tiktok.com"
    static let video = tt + "/@a/video/123"
    static let everything = Set(FilterSet.bundled.filters(for: .tiktok).map(\.id))

    private func neverTripped(_ page: Page) -> Bool {
        page.messages.allSatisfy { if case .tripped = $0 { false } else { true } }
    }
    private func isFree(_ page: Page) async throws -> Bool {
        try await page.js("!document.querySelector('[data-nel-lock], [data-nel-veil]')")
    }

    // MARK: What each page keeps

    static let feedNags = ["open-app", "plus", "popup", "popup-card", "sheet-mask", "sheet-card"]
    static let feedKept = ["header", "search-link", "menu", "bar", "tab-home", "tab-inbox", "tab-me", "slide1", "video", "login-tip", "login"]

    @Test func followingWithEverythingOn() async throws {
        let page = try await Page("tt-feed", at: Self.tt + "/following")
        try await page.expect(hidden: Self.feedNags + ["tab-discover", "suggested", "suggested-title", "account"], visible: Self.feedKept + ["slide2"])
        #expect(await page.eventually { page.messages.contains(.route(path: "/following", cls: .home, blocked: false)) })
        try await page.pause(0.6)
        #expect(try await isFree(page), "Following itself is not pinned")
        #expect(neverTripped(page))
    }

    @Test(arguments: [
        (FilterID.ttForYou, []), (.ttExplore, ["tab-discover"]), (.ttLive, []), (.ttOneVideo, []),
        (.ttSuggested, ["suggested", "account"]), (.ttNags, feedNags), (.ttMute, []),
    ])
    func eachFilterHidesOnlyItsOwnInTheFeed(filter: FilterID, hidden: [String]) async throws {
        let page = try await Page("tt-feed", at: Self.tt + "/following", enabled: [filter])
        let all = Self.feedKept + Self.feedNags + ["tab-discover", "suggested", "account"]
        try await page.expect(hidden: hidden, visible: all.filter { !hidden.contains($0) })
    }

    @Test(arguments: ["/", "/foryou"])
    func forYouIsBlocked(path: String) async throws {
        let page = try await Page("tt-feed", at: Self.tt + path)
        #expect(await page.eventually { page.messages.contains(.route(path: path, cls: .reelsFeed, blocked: true)) })
        try await page.expect(hidden: Self.feedKept)
        #expect(await page.eventually(10) { page.navigations == ["/following"] }, "the script's own fallback")

        let off = try await Page("tt-feed", at: Self.tt + path, enabled: Self.everything.subtracting([.ttForYou]))
        #expect(await off.eventually { off.messages.contains(.route(path: path, cls: .reelsFeed, blocked: false)) })
        try await off.expect(hidden: ["popup", "tab-discover"], visible: Self.feedKept)
    }

    @Test func movingToForYouInsideThePageIsReported() async throws {
        let page = try await Page("tt-feed", at: Self.tt + "/following")
        try await page.run("history.pushState({}, '', '/foryou')")
        #expect(await page.eventually { page.messages.contains(.route(path: "/foryou", cls: .reelsFeed, blocked: true)) })
        #expect(await page.eventually { try await !page.isVisible("slide1") })
    }

    @Test(arguments: ["/login", "/signup", "/setting", "/inbox", "/messages"])
    func nothingHidesOnProtectedRoutes(path: String) async throws {
        let page = try await Page("tt-feed", at: Self.tt + path)
        #expect(await page.eventually { page.messages.count >= 2 }, "the engine must be running")
        try await page.pause(0.6)
        try await page.expect(visible: Self.feedKept + Self.feedNags + ["tab-discover", "suggested", "account"])
        #expect(try await !page.js("document.getElementById('video').muted"))
        #expect(neverTripped(page))
    }

    @Test func searchKeepsWhatThePersonTyped() async throws {
        let guesses = ["guess-title", "guess1", "guess2"]
        let kept = ["search", "recent", "typed1", "typed2", "result", "tab-home", "tab-inbox"]
        let page = try await Page("tt-search", at: Self.tt + "/search")
        try await page.expect(hidden: guesses + ["tab-discover", "plus"], visible: kept)
        // The rows the page reuses once the title is gone are results.
        try await page.run("document.getElementById('guess-title').remove()")
        try await page.expect(visible: ["guess1", "guess2"])
        #expect(neverTripped(page))

        let alone = try await Page("tt-search", at: Self.tt + "/search", enabled: [.ttSuggested])
        try await alone.expect(hidden: guesses, visible: kept + ["tab-discover", "plus"])
        let off = try await Page("tt-search", at: Self.tt + "/search", enabled: Self.everything.subtracting([.ttSuggested]))
        try await off.expect(visible: guesses + kept)
    }

    static let videoNags = ["top-banner", "bottom-flow", "bottom-fixed", "sheet-app", "sheet-mask"]
    static let videoGrid = ["more-tab", "more", "more1", "end-list", "end1", "end-tip"]
    static let videoKept = ["main-video", "video", "info", "author", "like", "comments", "sheet-comments", "again"]

    @Test func openedVideoStaysAloneAndScrolls() async throws {
        let page = try await Page("tt-video", at: Self.video)
        try await page.expect(hidden: Self.videoNags + Self.videoGrid + ["after"], visible: Self.videoKept)
        #expect(await page.eventually { try await page.js("document.getElementById('video').muted") })
        try await page.pause(0.8)
        #expect(try await isFree(page), "no pager here, so nothing to hold")
        try await page.run("window.scrollTo(0, 600)")
        try await page.pause(0.3)
        #expect(try await page.number("window.scrollY") == 600)
        #expect(!page.messages.contains(.behavior(id: "tt.oneVideo", ok: true)))
        #expect(neverTripped(page))
    }

    @Test(arguments: [
        (FilterID.ttOneVideo, videoGrid), (.ttSuggested, ["after"]), (.ttNags, videoNags),
        (.ttForYou, []), (.ttExplore, []), (.ttLive, []), (.ttMute, []),
    ])
    func eachFilterHidesOnlyItsOwnUnderAVideo(filter: FilterID, hidden: [String]) async throws {
        let page = try await Page("tt-video", at: Self.video, enabled: [filter])
        let all = Self.videoKept + Self.videoNags + Self.videoGrid + ["after"]
        try await page.expect(hidden: hidden, visible: all.filter { !hidden.contains($0) })
        try await page.pause(0.6)
        #expect(try await isFree(page))
        #expect(try await page.js("document.getElementById('video').muted") == (filter == .ttMute))
    }

    @Test(arguments: ["/@user", "/tag/x"])
    func profileAndHashtagKeepTheirGrid(path: String) async throws {
        let nags = ["mask", "cta", "guide", "float", "plus"]
        let kept = ["name", "follow", "grid", "item1", "item1-link", "item2", "tab-home", "tab-inbox", "tab-me"]
        let page = try await Page("tt-profile", at: Self.tt + path)
        try await page.expect(hidden: nags + ["tab-discover"], visible: kept)
        #expect(neverTripped(page))
        let off = try await Page("tt-profile", at: Self.tt + path, enabled: Self.everything.subtracting([.ttNags]))
        try await off.expect(hidden: ["tab-discover"], visible: kept + nags)
    }

    /// Without a <main>, the watchdog measures <body>. Long enough for both of its checks.
    @Test(arguments: [("tt-feed", "/following"), ("tt-search", "/search"), ("tt-video", "/@a/video/123"), ("tt-profile", "/@user"), ("tt-pager", "/@a/video/123")])
    func watchdogStaysQuiet(fixture: String, path: String) async throws {
        let page = try await Page(fixture, at: Self.tt + path)
        try await page.pause(14)
        #expect(neverTripped(page))
    }

    // MARK: The pager of stacked slides

    private let wheel = "((id, x, y) => { const e = new WheelEvent('wheel', { deltaX: x, deltaY: y, bubbles: true, cancelable: true }); document.getElementById(id).dispatchEvent(e); return e.defaultPrevented; })"

    /// A one-finger drag, sent from nel's own world: a Mac cannot make a real TouchEvent, and what a script
    /// adds to an event is only seen in its world. True if the move was cancelled.
    private func drag(_ page: Page, _ id: String, x: Int, y: Int) async throws -> Bool {
        try await page.call("""
        const target = document.getElementById('\(id)');
        const send = (type, x, y) => { const e = new Event(type, { bubbles: true, cancelable: true });
          Object.defineProperty(e, 'touches', { value: [{ clientX: x, clientY: y }] }); target.dispatchEvent(e); return e.defaultPrevented; };
        send('touchstart', 100, 400);
        document.documentElement.setAttribute('data-test-drag', send('touchmove', 100 + \(x), 400 + \(y)));
        """)
        return try await page.js("document.documentElement.getAttribute('data-test-drag') === 'true'")
    }

    @Test func stackedSlidesArePinned() async throws {
        let page = try await Page("tt-pager", at: Self.video)
        #expect(await page.eventually { page.messages.contains(.behavior(id: "tt.oneVideo", ok: true)) })
        try await page.expect(hidden: ["s2", "like2", "s3"], visible: ["s1", "like1", "caption1", "video"])
        #expect(try await page.js("document.getElementById('track').hasAttribute('data-nel-lock')"))

        // Vertical swipes on the slide never reach the page.
        #expect(try await page.js("\(wheel)('s1', 0, 50)"))
        #expect(try await drag(page, "s1", x: 2, y: -60))
        #expect(try await page.number("moves") == 0)
        // Sideways ones, the caption's own scrolling, and taps do.
        #expect(try await !page.js("\(wheel)('s1', 50, 0)"))
        #expect(try await !page.js("\(wheel)('words1', 0, 50)"))
        #expect(try await !drag(page, "s1", x: 60, y: 2))
        #expect(try await !drag(page, "words1", x: 2, y: -60))
        #expect(try await page.number("moves") == 4)
        try await page.run("document.getElementById('like1').click()")
        #expect(try await page.text("document.title") == "liked")

        // Slides added later are covered too, and stay in the layout.
        try await page.run("const s = document.getElementById('s3').cloneNode(true); s.id = 's4'; s.removeAttribute('data-nel-veil'); track.append(s)")
        #expect(await page.eventually { try await !page.isVisible("s4") })
        #expect(try await page.number("document.getElementById('s4').offsetHeight") == 800)

        // Turning the filter off undoes all of it.
        try await page.update(Self.everything.subtracting([.ttOneVideo]))
        try await page.expect(visible: ["s1", "s2", "s3", "s4"])
        #expect(try await isFree(page))
        #expect(try await !page.js("\(wheel)('s1', 0, 50)"))
        #expect(neverTripped(page))
    }

    @Test func aSlideInTheMiddleIsPinned() async throws {
        let page = try await Page("tt-pager", at: Self.video, setup: "window.startAt = 1")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "tt.oneVideo", ok: true)) })
        try await page.expect(hidden: ["s1", "s3"], visible: ["s2", "like2"])
    }

    @Test func stackedSlidesMoveFreelyWithTheFilterOff() async throws {
        let page = try await Page("tt-pager", at: Self.video, enabled: Self.everything.subtracting([.ttOneVideo]))
        try await page.pause(0.8)
        #expect(try await isFree(page))
        try await page.expect(visible: ["s1", "s2", "s3"])
        #expect(try await !page.js("\(wheel)('s1', 0, 50)"))
        #expect(try await !drag(page, "s1", x: 2, y: -60))
        #expect(try await page.number("moves") == 2)
    }

    @Test func pinReleasesOnLeavingTheVideo() async throws {
        let page = try await Page("tt-pager", at: Self.video)
        #expect(await page.eventually { try await !page.isVisible("s2") })
        try await page.run("history.pushState({}, '', '/@a')")
        #expect(await page.eventually { try await page.isVisible("s2") })
        #expect(try await isFree(page))
    }
}
