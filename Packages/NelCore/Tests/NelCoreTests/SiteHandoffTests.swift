import XCTest
@testable import NelCore

final class SiteHandoffTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "nel.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testEachSiteIsTakenOnce() {
        let handoff = SiteHandoff(defaults: defaults)
        XCTAssertNil(handoff.take())
        for site in Site.allCases {
            handoff.leave(site)
            XCTAssertEqual(handoff.take(), site)
            XCTAssertNil(handoff.take())
        }
    }

    func testOldRequestIsDropped() {
        let handoff = SiteHandoff(defaults: defaults)
        let tap = Date(timeIntervalSince1970: 1_000)
        handoff.leave(.x, now: tap)
        XCTAssertNil(handoff.take(now: tap.addingTimeInterval(SiteHandoff.lifetime + 1)))
        XCTAssertNil(handoff.take(now: tap), "it is gone, not kept for later")
        handoff.leave(.x, now: tap)
        XCTAssertNil(handoff.take(now: tap.addingTimeInterval(-5)), "the clock went back")
    }

    func testUnknownAppReplacesAnEarlierRequest() {
        let handoff = SiteHandoff(defaults: defaults)
        handoff.leave(.tiktok)
        handoff.leave(nil)
        XCTAssertNil(handoff.take())
    }
}
