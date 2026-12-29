import Foundation
import Testing
@testable import NelCore

/// Instagram's Home when most of what it loads is hidden (PLAN section 24).
@MainActor
@Suite(.fewAtOnce) struct InstagramFeedTests {
    static let home = "https://www.instagram.com/"

    @Test func hiddenPostsKeepABoxOfOnePixel() async throws {
        let page = try await Page("ig-feed", at: Self.home)
        for id in ["r1", "a2"] {
            #expect(try await page.number("document.getElementById('\(id)').offsetHeight") == 1)
        }
        try await page.expect(hidden: ["r1", "a2"])
        try await page.setPaused(true)
        try await page.expect(visible: ["r1", "a2"])
        #expect(try await page.number("document.getElementById('r1').offsetHeight") == 600)
    }

    @Test func aFullyHiddenBatchDoesNotStopTheFeed() async throws {
        let page = try await Page("ig-feed", at: Self.home)
        #expect(await page.eventually(15) { try await page.js("!!document.getElementById('p5')") })
        try await page.expect(hidden: ["r1", "a2", "a3", "r4"], visible: ["p5", "p6"])
        #expect(try await page.number("scrollY") == 0, "it never moves the page")

        // With more than a screen of posts below, it asks for nothing else.
        let asked = try await page.number("window.asked")
        try await page.pause(4)
        #expect(try await page.number("window.asked") == asked)
        #expect(try await !page.js("!!document.getElementById('p8')"))
    }

    @Test func onlyPeopleYouFollow() async throws {
        let page = try await Page("ig-feed", at: Self.home, setup: "window.batches = ['pslnmbp']")
        try await page.expect(hidden: ["s2", "l3", "n4", "m5"], visible: ["p1", "b6", "p7"])
        #expect(try await page.number("document.getElementById('s2').offsetHeight") == 1)
        #expect(try await page.text("getComputedStyle(document.getElementById('main')).overflowAnchor") != "auto")
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })

        try await page.update([.igAds])
        try await page.expect(hidden: ["l3"], visible: ["s2", "n4", "m5"])
        try await page.setPaused(true)
        #expect(try await page.text("getComputedStyle(document.getElementById('main')).overflowAnchor") != "none")
    }

    @Test func givesUpWhenNothingComes() async throws {
        let page = try await Page("ig-feed", at: Self.home, setup: "window.batches = ['ra']")
        #expect(await page.eventually(20) { try await page.number("window.asked") == 10 })
        try await page.pause(4)
        #expect(try await page.number("window.asked") == 10)
    }

    @Test func givesUpWhenEverythingIsHidden() async throws {
        let page = try await Page("ig-feed", at: Self.home, setup: "window.batches = Array(40).fill('ra')")
        let posts = "document.querySelectorAll('article').length"
        #expect(await page.eventually(30) { try await page.number(posts) >= 24 })
        try await page.pause(5)
        let count = try await page.number(posts)
        #expect(count <= 28)
        try await page.pause(3)
        #expect(try await page.number(posts) == count)
    }

    @Test func leavesAFeedWithNothingHiddenAlone() async throws {
        let page = try await Page("ig-feed", at: Self.home, setup: "window.batches = ['p', 'p']")
        let off = try await Page("ig-feed", at: Self.home, enabled: [])
        try await page.pause(3)
        #expect(try await page.number("window.asked") == 0)
        #expect(try await off.number("window.asked") == 0)
    }
}
