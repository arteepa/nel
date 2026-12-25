import Foundation
import Testing
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct InstagramFilterTests {
    static let home = "https://www.instagram.com/"

    @Test func homeWithEverythingOn() async throws {
        let page = try await Page("ig-home", at: Self.home)
        try await page.expect(
            hidden: ["tab-reels", "reel-unit", "accounts", "suggested-en", "suggested-es", "ad-en", "ad-es", "banner", "dialog-app", "app-bar"],
            visible: ["bar-lookalike", "post", "post-link", "post-quote", "ad-quote", "main", "nav", "tab-home", "tab-search", "tab-dm", "tab-me", "header", "header-app", "dialog-other"])
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    @Test(arguments: [
        (FilterID.igReels, ["tab-reels"]), (.igFeedReels, ["reel-unit"]), (.igSuggested, ["accounts", "suggested-en", "suggested-es"]),
        (.igNags, ["banner", "dialog-app", "app-bar"]), (.igExplore, []), (.igFollowingFeed, []), (.igAds, ["ad-en", "ad-es"]),
    ])
    func eachFilterHidesOnlyItsOwn(filter: FilterID, hidden: [String]) async throws {
        let page = try await Page("ig-home", at: Self.home, enabled: [filter])
        let all = ["tab-reels", "reel-unit", "accounts", "suggested-en", "suggested-es", "ad-en", "ad-es", "banner", "dialog-app", "app-bar", "post"]
        try await page.expect(hidden: hidden, visible: all.filter { !hidden.contains($0) })
    }

    @Test func signedOutFrontPageOffersLogIn() async throws {
        let look = "(() => { const s = getComputedStyle(document.getElementById('login')), r = document.getElementById('login').getBoundingClientRect(); return [s.backgroundColor, s.borderRadius, getComputedStyle(document.querySelector('#login span')).color, Math.round(r.width)].join('|') })()"
        let plain = try await Page("ig-landing", at: Self.home, script: false)
        let before = try await plain.text(look)

        let counter = "window.clicks = 0; addEventListener('click', (e) => { if (e.target.closest('#login')) window.clicks++ }, true)"
        let page = try await Page("ig-landing", at: Self.home, setup: counter)
        #expect(await page.eventually { try await !page.isVisible("open") })
        #expect(try await page.number("window.clicks") == 1, "it opens Log in by itself")
        try await page.expect(hidden: ["open"], visible: ["login", "signup", "claim", "line"])
        #expect(try await page.text(look) == "rgb(70, 90, 250)|12px|rgb(255, 255, 255)|300")
        #expect(try await page.js("document.getElementById('login').getBoundingClientRect().height === document.getElementById('login').offsetHeight && getComputedStyle(document.getElementById('line')).textAlign === 'center'"))
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })

        // Turning the filter off, or pausing, puts the page back as it was.
        try await page.update([])
        #expect(await page.eventually { try await page.isVisible("open") })
        #expect(try await page.text(look) == before)
        #expect(try await page.text("document.getElementById('login').getAttribute('style')") == "cursor: pointer")
        try await page.update([.igNags])
        #expect(await page.eventually { try await !page.isVisible("open") })
        #expect(try await page.number("window.clicks") == 1, "once per document, so Back does not bounce")
        try await page.setPaused(true)
        #expect(await page.eventually { try await page.isVisible("open") })
        #expect(try await page.text(look) == before)
        #expect(try await !page.js("document.getElementById('line').hasAttribute('style')"))
    }

    @Test func logInAloneIsLeftAsItIs() async throws {
        let page = try await Page("ig-landing", at: Self.home, setup: "addEventListener('DOMContentLoaded', () => document.getElementById('open').remove())")
        try await page.pause(0.8)
        #expect(try await page.text("document.getElementById('login').getAttribute('style')") == "cursor: pointer")
    }

    @Test func homeRulesStayOnHome() async throws {
        let page = try await Page("ig-home", at: Self.home + "friend/")
        try await page.expect(hidden: ["tab-reels", "banner"], visible: ["reel-unit", "accounts", "suggested-en"])
    }

    @Test func contentAddedLater() async throws {
        let page = try await Page("ig-home", at: Self.home)
        try await page.run("""
        document.getElementById('feed').insertAdjacentHTML('beforeend',
          '<article id="l1"><div><span>Publicaciones sugeridas</span></div></article><article id="l2"><a href="/reel/Q/">v</a></article><article id="l3"><span>hola</span></article><section id="l4"><a href="/explore/people/">x</a></section>')
        """)
        try await page.expect(hidden: ["l1", "l2", "l4"], visible: ["l3"])
    }

    @Test func exploreKeepsSearch() async throws {
        let page = try await Page("ig-explore", at: Self.home + "explore/")
        let tiles = ["tile-post", "tile-reel", "tile-user-reel", "spinner"]
        try await page.expect(hidden: tiles, visible: ["search", "account", "account-link", "tab-search"])
        let search = try await Page("ig-explore", at: Self.home + "explore/search/keyword/?q=a")
        try await search.expect(visible: tiles + ["search"])
        let off = try await Page("ig-explore", at: Self.home + "explore/", enabled: [.igReels])
        try await off.expect(visible: tiles)
    }

    @Test func reelIsPinnedButUsable() async throws {
        let page = try await Page("ig-reel", at: Self.home + "reel/AAA/")
        #expect(await page.eventually { page.messages.contains(.behavior(id: "ig.reels", ok: true)) })
        try await page.expect(hidden: ["reel2"], visible: ["reel1", "like", "comments1"])
        #expect(try await page.text("getComputedStyle(document.getElementById('pager')).overflowY") == "hidden")

        // The page cannot scroll it on.
        try await page.run("document.getElementById('pager').scrollTo({ top: 800, behavior: 'instant' })")
        #expect(await page.eventually { try await page.number("document.getElementById('pager').scrollTop") < 3 })

        // Swipes on the video go nowhere; the ones on comments, and taps, reach the page.
        let wheel = "(id) => { const e = new WheelEvent('wheel', { deltaY: 50, bubbles: true, cancelable: true }); document.getElementById(id).dispatchEvent(e); return e.defaultPrevented; }"
        #expect(try await page.js("(\(wheel))('reel1')"))
        #expect(try await !page.js("(\(wheel))('comment')"))
        try await page.run("document.getElementById('like').click()")
        #expect(try await page.text("document.title") == "liked")
        try await page.run("document.getElementById('comments1').scrollTop = 100")
        try await page.pause(0.2)
        #expect(try await page.number("document.getElementById('comments1').scrollTop") == 100)

        // Reels loaded later are covered too, and stay in the layout.
        try await page.run("const r = document.getElementById('reel2').cloneNode(true); r.id = 'reel3'; r.removeAttribute('data-nel-veil'); document.getElementById('pager').append(r)")
        #expect(await page.eventually { try await !page.isVisible("reel3") })
        #expect(try await page.number("document.getElementById('reel3').offsetHeight") > 100)

        // Leaving the reel, or turning the filter off, undoes all of it.
        try await page.update([])
        try await page.expect(visible: ["reel2", "reel3"])
        #expect(try await page.text("getComputedStyle(document.getElementById('pager')).overflowY") == "scroll")
        #expect(try await !page.js("(\(wheel))('reel1')"))
    }

    @Test func pinReleasesOnLeavingTheReel() async throws {
        let page = try await Page("ig-reel", at: Self.home + "reel/AAA/")
        #expect(await page.eventually { try await !page.isVisible("reel2") })
        try await page.run("history.pushState({}, '', '/direct/inbox/')")
        #expect(await page.eventually { try await page.isVisible("reel2") })
        #expect(try await page.text("getComputedStyle(document.getElementById('pager')).overflowY") == "scroll")
    }

    @Test func singleReelWithCommentsScrolls() async throws {
        let page = try await Page("ig-reel-single", at: Self.home + "reel/AAA/")
        try await page.pause(1)
        try await page.run("window.scrollTo(0, 600)")
        try await page.pause(0.3)
        #expect(try await page.number("window.scrollY") == 600)
        try await page.expect(visible: ["comments", "more"])
        #expect(try await page.js("!document.querySelector('[data-nel-lock], [data-nel-veil]')"))
    }
}
