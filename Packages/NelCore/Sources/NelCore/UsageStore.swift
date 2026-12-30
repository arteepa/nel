import Foundation

/// Time spent on each site per day, the daily limits, and the extra time asked for. Stored in `UserDefaults`,
/// on the iPhone only: seconds per site, nothing about what was looked at. Use from the main thread.
public final class UsageStore {
    /// What one request for more time adds.
    public static let extensionMinutes = 15
    static let daysKept = 30
    private static let daysKey = "usage.days"

    /// What the interface shows about one site today, in whole minutes so that it changes once a minute.
    public struct Status: Equatable, Sendable {
        public let usedMinutes: Int
        public let limitMinutes: Int?
        /// Rounded up: it reads 1 until the time is up. `nil` without a limit.
        public let remainingMinutes: Int?
        /// Requests for more time today.
        public let extensions: Int

        public var isOver: Bool { remainingMinutes == 0 }
    }

    private struct Day: Codable {
        var seconds: [String: Double] = [:]
        /// Seconds allowed today on top of the limit.
        var extra: [String: Double] = [:]
        var extensions: [String: Int] = [:]
    }

    private let defaults: UserDefaults
    private let calendar: Calendar
    private var days: [String: Day]

    public init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        days = defaults.data(forKey: Self.daysKey).flatMap { try? JSONDecoder().decode([String: Day].self, from: $0) } ?? [:]
    }

    // MARK: - Time

    public func seconds(for site: Site, on date: Date) -> TimeInterval {
        days[key(date)]?.seconds[site.rawValue] ?? 0
    }

    public func add(_ seconds: TimeInterval, to site: Site, at date: Date) {
        guard seconds > 0 else { return }
        days[key(date), default: Day()].seconds[site.rawValue, default: 0] += seconds
        save()
    }

    /// The day of `date` and the ones before it, `days` in all.
    public func total(for site: Site, days count: Int, ending date: Date) -> TimeInterval {
        (0..<count).reduce(0) { sum, back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: date) else { return sum }
            return sum + seconds(for: site, on: day)
        }
    }

    // MARK: - Limits

    /// Minutes a day. `nil` is no limit.
    public func limit(for site: Site) -> Int? {
        let minutes = defaults.integer(forKey: limitKey(site))
        return minutes > 0 ? minutes : nil
    }

    public func setLimit(_ minutes: Int?, for site: Site) {
        if let minutes, minutes > 0 {
            defaults.set(minutes, forKey: limitKey(site))
        } else {
            defaults.removeObject(forKey: limitKey(site))
        }
    }

    /// Gives the site fifteen more minutes today, counted from now when the time was already up.
    public func extend(_ site: Site, at date: Date) {
        guard let limit = limit(for: site) else { return }
        let base = Double(limit * 60)
        var day = days[key(date)] ?? Day()
        let allowed = base + (day.extra[site.rawValue] ?? 0)
        let used = day.seconds[site.rawValue] ?? 0
        day.extra[site.rawValue] = max(used, allowed) - base + Double(Self.extensionMinutes * 60)
        day.extensions[site.rawValue, default: 0] += 1
        days[key(date)] = day
        save()
    }

    public func status(for site: Site, at date: Date) -> Status {
        let day = days[key(date)]
        let used = day?.seconds[site.rawValue] ?? 0
        let limit = limit(for: site)
        let remaining = limit.map { Double($0 * 60) + (day?.extra[site.rawValue] ?? 0) - used }
        return Status(usedMinutes: Int(used / 60), limitMinutes: limit,
                      remainingMinutes: remaining.map { max(0, Int(($0 / 60).rounded(.up))) },
                      extensions: day?.extensions[site.rawValue] ?? 0)
    }

    // MARK: - Storage

    private func limitKey(_ site: Site) -> String { "limit.\(site.rawValue)" }

    /// Sorts by date as text.
    private func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func save() {
        for old in days.keys.sorted().dropLast(Self.daysKept) { days[old] = nil }
        defaults.set(try? JSONEncoder().encode(days), forKey: Self.daysKey)
    }
}
