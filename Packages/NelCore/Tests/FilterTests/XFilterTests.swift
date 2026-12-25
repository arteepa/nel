import Foundation
import Testing
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct XFilterTests {
    static let x = "https://x.com"
    static let withoutForYou: Set<FilterID> = [.xExplore, .xWhoToFollow, .xPromoted, .xImmersive, .xNags]

    @Test func legacyHome() async throws {
        let page = try await Page("x-home-legacy", at: Self.x + "/home")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.forYou", ok: true)) })
        try await page.expect(
            hidden: ["tab-foryou", "promoted", "label-en", "label-es", "wtf-title", "wtf-user", "wtf-more", "bar"],
            visible: ["tab-explore", "tab-following", "timeline", "tweet", "nav", "tab-home", "tab-notifications", "tab-dm"])
        #expect(try await page.number("clicks") == 1)
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    @Test func newHome() async throws {
        let page = try await Page("x-home-new", at: Self.x + "/home")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.forYou", ok: true)) })
        #expect(try await page.js("document.getElementById('tab-following').getAttribute('aria-selected') === 'true'"))
        try await page.expect(
            hidden: ["tab-foryou", "label-en", "label-es", "wtf", "sheet", "prompt"],
            visible: ["tab-explore", "tab-following", "tab-list", "timeline", "tweet", "bottom", "nav", "tab-home"])
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    @Test(arguments: [
        (FilterID.xExplore, []), (.xWhoToFollow, ["wtf-title", "wtf-user", "wtf-more"]),
        (.xPromoted, ["promoted", "label-en", "label-es"]), (.xNags, ["bar"]), (.xImmersive, []), (.xForYou, ["tab-foryou"]),
    ])
    func eachFilterHidesOnlyItsOwn(filter: FilterID, hidden: [String]) async throws {
        let page = try await Page("x-home-legacy", at: Self.x + "/home", enabled: [filter])
        #expect(await page.eventually { try await page.isVisible("timeline") })
        let all = ["tab-foryou", "tab-explore", "wtf-title", "wtf-user", "wtf-more", "promoted", "label-en", "label-es", "bar", "tweet"]
        try await page.expect(hidden: hidden, visible: all.filter { !hidden.contains($0) })
        #expect(try await page.number("clicks") == (filter == .xForYou ? 1 : 0))
    }

    @Test(arguments: ["x-home-legacy", "x-home-new"])
    func curtainLiftsWhenFollowingCannotBeSelected(fixture: String) async throws {
        let page = try await Page(fixture, at: Self.x + "/home", setup: "window.stubborn = true")
        try await page.expect(hidden: ["timeline"], visible: ["tab-following"])
        #expect(await page.eventually(10) { try await page.isVisible("timeline") })
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.forYou", ok: false)) })
        try await page.pause(1.2)
        let clicks = try await page.number("clicks")
        #expect((1...3).contains(clicks))
        try await page.expect(visible: ["timeline", "tweet"])
    }

    @Test func alreadyOnFollowingIsNotClicked() async throws {
        let page = try await Page("x-home-legacy", at: Self.x + "/someone")
        try await page.run("pick(document.querySelectorAll('[role=tab]')[1]); clicks = 0; history.pushState({}, '', '/home')")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.forYou", ok: true)) })
        #expect(try await page.number("clicks") == 0)
        try await page.expect(visible: ["timeline"])
    }

    /// The first tab list may be a bar of links: never follow one, never hide its first entry.
    @Test func linkTabsAreLeftAlone() async throws {
        let page = try await Page("x-home-legacy", at: Self.x + "/home", setup: """
        addEventListener('DOMContentLoaded', () => { document.querySelector('[role=tablist]').innerHTML =
          '<div id="l1" role="presentation"><a role="tab" href="/explore/x">A</a></div><div id="l2" role="presentation"><a role="tab" href="/notifications">B</a></div>'; });
        """)
        #expect(await page.eventually(10) { try await page.isVisible("timeline") })
        try await page.expect(visible: ["l1", "l2"])
        #expect(page.navigations.isEmpty)
    }

    @Test func statusPage() async throws {
        let page = try await Page("x-status", at: Self.x + "/someone/status/123")
        try await page.expect(hidden: ["promoted", "wtf-title", "wtf-user", "wtf-more"],
                              visible: ["tab-explore", "tweet", "timeline", "navbar"])
    }

    @Test func exploreKeepsOnlySearch() async throws {
        let feed = ["tabs", "trend", "news", "post", "spinner"]
        let kept = ["search", "suggestion", "suggestion-cell", "nav", "tab-home", "tab-explore"]
        for path in ["/explore", "/explore/tabs/trending"] {
            let page = try await Page("x-explore", at: Self.x + path)
            try await page.expect(hidden: feed, visible: kept)
            #expect(page.messages.contains(.route(path: path, cls: .explore, blocked: false)))
        }
        // Results and their own tabs are what the person asked for.
        let results = try await Page("x-explore", at: Self.x + "/search?q=a")
        try await results.expect(visible: feed + kept)
        let off = try await Page("x-explore", at: Self.x + "/explore", enabled: [.xNags])
        try await off.expect(visible: feed + kept)
    }

    /// Emptying Explore is the point, so the watchdog must not bring it back.
    @Test func emptiedExploreIsNotPaused() async throws {
        let page = try await Page("x-explore", at: Self.x + "/explore")
        try await page.pause(6)
        try await page.expect(hidden: ["trend", "post"], visible: ["search"])
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    @Test func followerListsStay() async throws {
        let page = try await Page("x-followers", at: Self.x + "/someone/followers")
        try await page.expect(visible: ["user1", "user2"])
        // The rule itself is live on this route.
        let profile = try await Page("x-status", at: Self.x + "/someone")
        try await profile.expect(hidden: ["wtf-user"], visible: ["tweet"])
    }

    @Test func legacyTimelineSectionIsNeverTheUnit() async throws {
        let page = try await Page("x-home-legacy", at: Self.x + "/home", enabled: [.xWhoToFollow])
        try await page.run("document.getElementById('timeline').insertAdjacentHTML('beforeend', '<a href=\"/i/connect_people\">x</a>')")
        try await page.pause(0.3)
        try await page.expect(hidden: ["wtf-more"], visible: ["timeline", "tweet"])
    }

    @Test func videoIsPinned() async throws {
        let page = try await Page("x-video", at: Self.x + "/someone/status/123/video/1")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.immersive", ok: true)) })
        try await page.expect(hidden: ["v2"], visible: ["v1", "like"])
        try await page.run("document.getElementById('like').click(); document.getElementById('pager').scrollTo({ top: 800, behavior: 'instant' })")
        #expect(try await page.text("document.title") == "liked")
        #expect(await page.eventually { try await page.number("document.getElementById('pager').scrollTop") < 3 })

        let off = try await Page("x-video", at: Self.x + "/someone/status/123/video/1", enabled: Self.withoutForYou.subtracting([.xImmersive]))
        try await off.pause(0.6)
        try await off.expect(visible: ["v1"])
        #expect(try await off.js("!document.querySelector('[data-nel-lock], [data-nel-veil]')"))
    }

    /// The path stays the same while this player moves on, so only the script can hold it.
    @Test func signedInPlayerIsPinned() async throws {
        let page = try await Page("x-player", at: Self.x + "/someone/status/123/mediaViewer?currentTweet=123&currentTweetUser=someone")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "x.immersive", ok: true)) })
        try await page.expect(hidden: ["p2", "p3"], visible: ["p1", "like1"])
        try await page.run("document.getElementById('pager').scrollTo({ top: 800, behavior: 'instant' })")
        #expect(await page.eventually { try await page.number("document.getElementById('pager').scrollTop") < 3 })
    }

    @Test func horizontalGalleryIsNotPinned() async throws {
        let page = try await Page("x-gallery", at: Self.x + "/someone/status/123/photo/1")
        try await page.pause(0.8)
        #expect(try await page.js("!document.querySelector('[data-nel-lock], [data-nel-veil]')"))
        try await page.run("window.scrollTo(0, 500)")
        #expect(try await page.number("window.scrollY") == 500)
    }
}
