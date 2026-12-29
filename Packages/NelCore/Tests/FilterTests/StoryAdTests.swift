import Foundation
import Testing
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct StoryAdTests {
    private func open(_ query: String = "", enabled: Set<FilterID>? = nil, setup: String? = nil) async throws -> Page {
        try await Page("ig-stories", at: "https://www.instagram.com/stories/ana/1/?\(query)", enabled: enabled, setup: setup)
    }
    private func lands(_ page: Page, on name: String) async -> Bool {
        await page.eventually { try await page.text("stories[at]") == name }
    }

    @Test(arguments: ["zones", "buttons"]) func skipsForwardsAndBack(_ mode: String) async throws {
        let page = try await open("mode=\(mode)")
        // The next story, already in the page beside this one, is an ad; this one is not.
        try await page.pause(1)
        #expect(try await page.text("stories[at]") == "ana")
        try await page.run("tapAt(360)")
        #expect(await lands(page, on: "beto"))
        // Past the time in which a step still counts as part of the last one.
        try await page.pause(1.7)
        #expect(try await page.text("moves.join()") == "1,1")
        try await page.run("tapAt(20)")
        #expect(await lands(page, on: "ana"))
        try await page.pause(1.5)
        #expect(try await page.text("moves.join()") == "1,1,-1,-1")
    }

    @Test func anAdReachedByItselfIsSkippedForwards() async throws {
        let page = try await open()
        try await page.run("tapAt(20)")
        try await page.pause(1.7)
        try await page.run("go(1)")
        #expect(await lands(page, on: "beto"))
    }

    @Test func severalAdsInARowKeepTheDirection() async throws {
        let page = try await open("list=ana,ad1,ad2,beto&at=3")
        try await page.run("tapAt(20)")
        #expect(await lands(page, on: "ana"))
        #expect(try await page.text("moves.join()") == "-1,-1,-1")
    }

    @Test func givesUpWhenThePageDoesNotMove() async throws {
        let page = try await open("list=ad1,ana&mode=stuck")
        #expect(await page.eventually(20) { try await page.number("moves.length") == 5 })
        try await page.pause(2)
        #expect(try await page.number("moves.length") == 5)
    }

    @Test func neverRunsThroughEndlessAds() async throws {
        let page = try await open("list=" + (0..<30).map { "ad\($0)" }.joined(separator: ","))
        #expect(await page.eventually(20) { try await page.number("moves.length") == 8 })
        try await page.pause(2)
        #expect(try await page.number("moves.length") == 8)
    }

    @Test func neverTapsALink() async throws {
        let page = try await open("list=ad1,ana&mode=link")
        try await page.pause(2.5)
        #expect(page.navigations.isEmpty)
    }

    @Test func waitsWhileThePersonWritesOrTheFilterIsOff() async throws {
        let writing = try await open("list=ana,ad1,beto")
        try await writing.run("""
        const i = document.createElement('input'); document.body.append(i); i.focus(); go(1)
        """)
        try await writing.pause(1.5)
        #expect(try await writing.text("stories[at]") == "ad1")

        let off = try await open("list=ad1,ana", enabled: [.igReels])
        try await off.pause(1.5)
        #expect(try await off.text("stories[at]") == "ad1")
    }

    /// Our own step must not pass for the person turning the sound on.
    @Test func aStepDoesNotUnmute() async throws {
        let page = try await open("list=ad1,ana,beto")
        try await page.run("""
        const v = document.createElement('video'); v.id = 'v'; v.style.cssText = 'position:fixed;top:700px;width:100px;height:60px';
        document.body.append(v); const old = go; go = (by) => { old(by); v.muted = false }
        """)
        #expect(await lands(page, on: "ana"))
        #expect(await page.eventually { try await page.js("v.muted") })
    }
}
