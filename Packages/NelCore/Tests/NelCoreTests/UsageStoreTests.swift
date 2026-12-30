import XCTest
@testable import NelCore

final class UsageStoreTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)

    override func setUpWithError() throws {
        suite = "nel.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Hermosillo"))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store() -> UsageStore { UsageStore(defaults: defaults, calendar: calendar) }

    private func time(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testTimeIsKeptPerSiteAndPerDay() {
        let usage = store()
        usage.add(90, to: .instagram, at: time(28, 23, 59))
        usage.add(30, to: .instagram, at: time(29, 0, 1))
        usage.add(600, to: .x, at: time(29))
        usage.add(-5, to: .x, at: time(29))

        XCTAssertEqual(usage.seconds(for: .instagram, on: time(28)), 90)
        XCTAssertEqual(usage.seconds(for: .instagram, on: time(29)), 30)
        XCTAssertEqual(usage.seconds(for: .x, on: time(29)), 600)
        XCTAssertEqual(usage.seconds(for: .tiktok, on: time(29)), 0)
        XCTAssertEqual(usage.total(for: .instagram, days: 7, ending: time(29)), 120)
        XCTAssertEqual(usage.total(for: .instagram, days: 1, ending: time(29)), 30)

        let reopened = store()
        XCTAssertEqual(reopened.seconds(for: .instagram, on: time(28)), 90)
        XCTAssertEqual(reopened.status(for: .x, at: time(29)).usedMinutes, 10)
    }

    func testWithoutALimitNothingIsEverOver() {
        let usage = store()
        usage.add(5 * 3600, to: .tiktok, at: time(29))
        let status = usage.status(for: .tiktok, at: time(29))
        XCTAssertEqual(status.usedMinutes, 300)
        XCTAssertNil(status.limitMinutes)
        XCTAssertNil(status.remainingMinutes)
        XCTAssertFalse(status.isOver)

        usage.extend(.tiktok, at: time(29))
        XCTAssertEqual(usage.status(for: .tiktok, at: time(29)).extensions, 0, "there is nothing to extend")
    }

    func testLimitCountsDownAndEnds() {
        let usage = store()
        usage.setLimit(20, for: .instagram)
        XCTAssertEqual(usage.status(for: .instagram, at: time(29)).remainingMinutes, 20)
        XCTAssertNil(usage.status(for: .x, at: time(29)).limitMinutes, "each site has its own limit")

        usage.add(1, to: .instagram, at: time(29))
        XCTAssertEqual(usage.status(for: .instagram, at: time(29)).remainingMinutes, 20, "rounded up")
        usage.add(19 * 60, to: .instagram, at: time(29))
        XCTAssertEqual(usage.status(for: .instagram, at: time(29)).remainingMinutes, 1)
        XCTAssertFalse(usage.status(for: .instagram, at: time(29)).isOver)
        usage.add(59, to: .instagram, at: time(29))
        XCTAssertEqual(usage.status(for: .instagram, at: time(29)).remainingMinutes, 0)
        XCTAssertTrue(usage.status(for: .instagram, at: time(29)).isOver)

        XCTAssertFalse(usage.status(for: .instagram, at: time(30)).isOver, "a new day starts from zero")
        XCTAssertEqual(store().limit(for: .instagram), 20)

        usage.setLimit(nil, for: .instagram)
        XCTAssertFalse(usage.status(for: .instagram, at: time(29)).isOver)
        usage.setLimit(0, for: .instagram)
        XCTAssertNil(usage.limit(for: .instagram))
    }

    func testExtensionAddsFifteenMinutesForToday() {
        let usage = store()
        usage.setLimit(10, for: .x)
        usage.add(600, to: .x, at: time(29))
        XCTAssertTrue(usage.status(for: .x, at: time(29)).isOver)

        usage.extend(.x, at: time(29))
        var status = usage.status(for: .x, at: time(29))
        XCTAssertEqual(status.remainingMinutes, 15)
        XCTAssertEqual(status.extensions, 1)

        usage.add(900, to: .x, at: time(29))
        XCTAssertTrue(usage.status(for: .x, at: time(29)).isOver)
        usage.extend(.x, at: time(29))
        status = store().status(for: .x, at: time(29))
        XCTAssertEqual(status.remainingMinutes, 15)
        XCTAssertEqual(status.extensions, 2)

        status = usage.status(for: .x, at: time(30))
        XCTAssertEqual(status.remainingMinutes, 10, "extra time ends with the day")
        XCTAssertEqual(status.extensions, 0)
    }

    func testExtensionCountsFromNowAfterTheLimitWasLowered() {
        let usage = store()
        usage.setLimit(60, for: .instagram)
        usage.add(40 * 60, to: .instagram, at: time(29))
        usage.setLimit(10, for: .instagram)
        XCTAssertTrue(usage.status(for: .instagram, at: time(29)).isOver)

        usage.extend(.instagram, at: time(29))
        XCTAssertEqual(usage.status(for: .instagram, at: time(29)).remainingMinutes, 15)
    }

    func testOldDaysAreDropped() {
        let usage = store()
        let start = time(1)
        for back in 0..<40 {
            usage.add(60, to: .x, at: calendar.date(byAdding: .day, value: -back, to: start)!)
        }
        let reopened = store()
        XCTAssertEqual(reopened.total(for: .x, days: 60, ending: start), 30 * 60)
        XCTAssertEqual(reopened.seconds(for: .x, on: start), 60)
    }
}
