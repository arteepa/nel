import Foundation
import Testing
@testable import NelCore

@MainActor
@Suite(.fewAtOnce) struct SoundTests {
    static let post = "https://x.com/someone/status/123"

    private func muted(_ page: Page, _ ids: String...) async throws -> Bool {
        try await page.js("\(ids).every((id) => document.getElementById(id).muted)")
    }

    @Test func videosStartMutedAndStayMuted() async throws {
        let page = try await Page("sound", at: Self.post)
        #expect(await page.eventually { try await self.muted(page, "v1", "v2") })
        // The site turns the sound on by itself, as it does when it remembers the last choice.
        try await page.run("v2.muted = false")
        #expect(await page.eventually { try await self.muted(page, "v2") })
        // Nothing on the page could turn these back on.
        #expect(try await !muted(page, "tiny"))
        #expect(try await !muted(page, "voice"))
        #expect(page.messages.allSatisfy { if case .tripped = $0 { false } else { true } })
    }

    @Test func aTapOnThePageTurnsTheSoundOn() async throws {
        let page = try await Page("sound", at: Self.post)
        #expect(await page.eventually { try await self.muted(page, "v1") })
        try await page.run("document.getElementById('speaker').click()")
        try await page.pause(0.6)
        #expect(try await !muted(page, "v1"))
        #expect(try await muted(page, "v2"))

        // Muted again by the person, then unmuted by the site long after the tap.
        try await page.run("document.getElementById('speaker').click()")
        try await page.pause(1.3)
        try await page.run("v1.muted = false")
        #expect(await page.eventually { try await self.muted(page, "v1") })
    }

    @Test func aTapElsewhereDoesNotUnmuteANewVideo() async throws {
        let page = try await Page("sound", at: Self.post)
        #expect(await page.eventually { try await self.muted(page, "v1") })
        try await page.run("""
        document.getElementById('like').click();
        const v = document.createElement('video'); v.id = 'late'; document.querySelector('main').append(v)
        """)
        #expect(await page.eventually { try await self.muted(page, "late") })
    }

    @Test func openingAVideoKeepsItMuted() async throws {
        let page = try await Page("sound", at: Self.post)
        #expect(await page.eventually { try await self.muted(page, "v1") })
        try await page.run("document.getElementById('open').click()")
        #expect(await page.eventually { try await self.muted(page, "v1", "v3") })
        try await page.pause(0.6)
        #expect(try await muted(page, "v1"))
        // The sound button still works there.
        try await page.run("document.getElementById('speaker').click()")
        try await page.pause(0.6)
        #expect(try await !muted(page, "v1"))
    }

    @Test func offPausedAndMessagesAreLeftAlone() async throws {
        let off = try await Page("sound", at: Self.post, enabled: [.xExplore])
        try await off.pause(0.6)
        #expect(try await !muted(off, "v1"))

        let dm = try await Page("sound", at: "https://x.com/messages/1")
        try await dm.pause(0.6)
        #expect(try await !muted(dm, "v1"))

        let page = try await Page("sound", at: Self.post)
        #expect(await page.eventually { try await self.muted(page, "v1") })
        try await page.setPaused(true)
        try await page.run("v1.muted = false")
        try await page.pause(0.6)
        #expect(try await !muted(page, "v1"))
    }

    @Test func oneUnmuteLastsThroughStories() async throws {
        let page = try await Page("sound", at: "https://www.instagram.com/stories/someone/1/")
        #expect(await page.eventually { try await self.muted(page, "v1") })
        try await page.run("document.getElementById('speaker').click()")
        try await page.pause(0.6)
        try await page.run("history.pushState({}, '', '/stories/someone/2/'); v2.muted = false")
        try await page.pause(1.3)
        #expect(try await !muted(page, "v2"))

        try await page.run("history.pushState({}, '', '/someone/')")
        #expect(await page.eventually { try await self.muted(page, "v1", "v2") })
    }
}
