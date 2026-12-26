import Foundation

public struct FilterID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// The filters the app or its tests name. The catalog itself is in `filters.json`.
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

    static let ttForYou = FilterID(rawValue: "tt.forYou")
    static let ttExplore = FilterID(rawValue: "tt.explore")
    static let ttLive = FilterID(rawValue: "tt.live")
    static let ttOneVideo = FilterID(rawValue: "tt.oneVideo")
    static let ttSuggested = FilterID(rawValue: "tt.suggested")
    static let ttNags = FilterID(rawValue: "tt.nags")
    static let ttMute = FilterID(rawValue: "tt.mute")
}

public struct FilterInfo: Identifiable, Equatable, Sendable {
    public let id: FilterID
    public let site: Site
    /// Texts from the filters file by language code. Show them as plain text.
    public let title: [String: String]
    public let detail: [String: String]
    public let defaultOn: Bool

    public init(id: FilterID, site: Site, title: [String: String], detail: [String: String], defaultOn: Bool) {
        self.id = id
        self.site = site
        self.title = title
        self.detail = detail
        self.defaultOn = defaultOn
    }

    init(_ entry: FilterEntry, site: Site) {
        self.init(id: FilterID(rawValue: entry.id), site: site, title: entry.title, detail: entry.detail, defaultOn: entry.default)
    }

    /// In that language, else in English, else the id.
    public func title(for languageCode: String) -> String { title[languageCode] ?? title["en"] ?? id.rawValue }

    /// In that language, else in English, else nothing.
    public func detail(for languageCode: String) -> String { detail[languageCode] ?? detail["en"] ?? "" }
}
