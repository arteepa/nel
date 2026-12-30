import NelCore
import XCTest
@testable import Nel

/// How the app counts time on a site. No page is loaded.
@MainActor
final class TimeLimitTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000)

    override func setUp() async throws {
        suite = "NelTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testTimeCountsOnTheSiteShowing() {
        let model = AppModel(defaults: defaults)
        model.select(.instagram)
        model.tick(at: start, counting: true)
        for second in 1...120 { model.tick(at: start + Double(second), counting: true) }
        XCTAssertEqual(model.usage(for: .instagram).usedMinutes, 2)
        XCTAssertEqual(model.usage(for: .x).usedMinutes, 0)

        model.select(.x)
        for second in 121...180 { model.tick(at: start + Double(second), counting: true) }
        XCTAssertEqual(model.usage(for: .x).usedMinutes, 1)
        XCTAssertEqual(model.usage(for: .instagram).usedMinutes, 2)
        XCTAssertEqual(AppModel(defaults: defaults).minutes(on: .x, days: 1, ending: start), 1, "kept between launches")
    }

    func testTimeAwayIsNotCounted() {
        let model = AppModel(defaults: defaults)
        model.tick(at: start, counting: true)
        // Settings open, or the app left: the last second counts and then nothing does.
        model.tick(at: start + 1, counting: false)
        model.tick(at: start + 2, counting: false)
        model.tick(at: start + 600, counting: true)
        // Suspended without notice: the gap is too long to be time on the site.
        model.tick(at: start + 1200, counting: true)
        model.tick(at: start + 1201, counting: true)
        XCTAssertEqual(model.minutes(on: model.selected, days: 1, ending: start), 0)
        for second in 1...58 { model.tick(at: start + 1201 + Double(second), counting: true) }
        XCTAssertEqual(model.usage(for: model.selected).usedMinutes, 1)
    }

    func testLimitStopsTheCountAndMoreTimeResumesIt() {
        let model = AppModel(defaults: defaults)
        model.select(.tiktok)
        model.setLimit(1, for: .tiktok)
        XCTAssertEqual(model.limit(for: .tiktok), 1)
        XCTAssertEqual(model.usage(for: .tiktok).remainingMinutes, 1)

        for second in 0...300 { model.tick(at: start + Double(second), counting: true) }
        XCTAssertTrue(model.usage(for: .tiktok).isOver)
        XCTAssertEqual(model.usage(for: .tiktok).usedMinutes, 1, "a covered site counts no more")
        XCTAssertFalse(model.usage(for: .instagram).isOver, "the other sites stay open")

        model.addTime(to: .tiktok, at: start + 300)
        XCTAssertEqual(model.usage(for: .tiktok).remainingMinutes, 15)
        XCTAssertEqual(model.usage(for: .tiktok).extensions, 1)

        model.setLimit(nil, for: .tiktok)
        XCTAssertNil(model.usage(for: .tiktok).remainingMinutes)
    }
}
