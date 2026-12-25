import Foundation

public struct FilterID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public extension FilterID {
    static let igReels = FilterID(rawValue: "ig.reels")
    static let igFeedReels = FilterID(rawValue: "ig.feedReels")
    static let igExplore = FilterID(rawValue: "ig.explore")
    static let igSuggested = FilterID(rawValue: "ig.suggested")
    static let igAds = FilterID(rawValue: "ig.ads")
    static let igFollowingFeed = FilterID(rawValue: "ig.followingFeed")
    static let igNags = FilterID(rawValue: "ig.nags")
    static let igMute = FilterID(rawValue: "ig.mute")

    static let xForYou = FilterID(rawValue: "x.forYou")
    static let xExplore = FilterID(rawValue: "x.explore")
    static let xWhoToFollow = FilterID(rawValue: "x.whoToFollow")
    static let xPromoted = FilterID(rawValue: "x.promoted")
    static let xImmersive = FilterID(rawValue: "x.immersive")
    static let xNags = FilterID(rawValue: "x.nags")
    static let xMute = FilterID(rawValue: "x.mute")
}

public struct FilterInfo: Identifiable, Sendable {
    public let id: FilterID
    public let site: Site
    /// Localisation keys, "filter.<rawValue>.title" and "filter.<rawValue>.detail". The app supplies the strings.
    public let titleKey: String
    public let detailKey: String
    public let defaultOn: Bool

    public init(id: FilterID, site: Site, titleKey: String, detailKey: String, defaultOn: Bool) {
        self.id = id
        self.site = site
        self.titleKey = titleKey
        self.detailKey = detailKey
        self.defaultOn = defaultOn
    }
}

public enum FilterCatalog {
    /// Following has no stories, so Instagram opens on its normal Home (the user's decision, 2026-12-24).
    private static let offByDefault: Set<FilterID> = [.igFollowingFeed]

    public static func filters(for site: Site) -> [FilterInfo] {
        let ids: [FilterID] = switch site {
        case .instagram: [.igReels, .igFeedReels, .igExplore, .igSuggested, .igAds, .igFollowingFeed, .igNags, .igMute]
        case .x: [.xForYou, .xExplore, .xWhoToFollow, .xPromoted, .xImmersive, .xNags, .xMute]
        }
        return ids.map {
            FilterInfo(id: $0, site: site, titleKey: "filter.\($0.rawValue).title",
                       detailKey: "filter.\($0.rawValue).detail", defaultOn: !offByDefault.contains($0))
        }
    }

    static func info(for id: FilterID) -> FilterInfo? {
        Site.allCases.lazy.flatMap(filters(for:)).first { $0.id == id }
    }
}
