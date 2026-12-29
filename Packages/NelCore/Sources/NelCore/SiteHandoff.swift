import Foundation

/// The site asked for on a block screen, left by the extension for the app to pick up when it opens.
public struct SiteHandoff {
    private static let siteKey = "handoff.site"
    private static let dateKey = "handoff.date"
    /// After this, nel did not open from that tap, and a later visit should stay where the person left it.
    static let lifetime: TimeInterval = 30

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// `nil` drops an earlier request, so that it cannot answer for this tap.
    public func leave(_ site: Site?, now: Date = Date()) {
        defaults.set(site?.rawValue, forKey: Self.siteKey)
        defaults.set(now, forKey: Self.dateKey)
    }

    /// Works once for each tap.
    public func take(now: Date = Date()) -> Site? {
        defer {
            defaults.removeObject(forKey: Self.siteKey)
            defaults.removeObject(forKey: Self.dateKey)
        }
        guard let site = defaults.string(forKey: Self.siteKey).flatMap(Site.init(rawValue:)),
              let date = defaults.object(forKey: Self.dateKey) as? Date,
              (0...Self.lifetime).contains(now.timeIntervalSince(date)) else { return nil }
        return site
    }
}
