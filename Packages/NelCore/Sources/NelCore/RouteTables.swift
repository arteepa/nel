import Foundation

public enum RouteClass: String, Codable, Sendable {
    case auth, settings, home, dm, post, reel, reelsFeed, explore, search, stories, notifications, compose, media, profile, other
}

/// One row of a site's route table. Also serialised for the page script, which needs only
/// `pattern`, `cls` and `blockedBy`; rewrites and pins are applied by Swift alone.
public struct RouteRule: Codable, Equatable, Sendable {
    /// Regex tested against the percent-encoded URL path (never the query), anchored with ^,
    /// in the syntax shared by NSRegularExpression and JS RegExp.
    public let pattern: String
    public let cls: RouteClass
    /// The route is blocked while this filter is enabled.
    public let blockedBy: FilterID?
    /// Where to go when blocked or rewritten; "$1" is capture group 1. Default: site home.
    public let redirect: String?
    /// Capture group holding a media id.
    public let pinGroup: Int?
    /// Full navigations go to `redirect` while this filter is enabled. The route is not blocked.
    public let rewrittenBy: FilterID?
    /// Skip the rewrite when the URL already has this query parameter.
    public let unlessQuery: String?
    /// The pin applies only while this filter is enabled.
    public let pinnedBy: FilterID?

    public init(pattern: String, cls: RouteClass, blockedBy: FilterID? = nil, redirect: String? = nil,
                pinGroup: Int? = nil, rewrittenBy: FilterID? = nil, unlessQuery: String? = nil,
                pinnedBy: FilterID? = nil) {
        self.pattern = pattern
        self.cls = cls
        self.blockedBy = blockedBy
        self.redirect = redirect
        self.pinGroup = pinGroup
        self.rewrittenBy = rewrittenBy
        self.unlessQuery = unlessQuery
        self.pinnedBy = pinnedBy
    }
}

enum RouteTables {
    static let instagram: [RouteRule] = [
        RouteRule(pattern: #"^/(accounts|challenge|auth_platform|oauth|consent|legal|privacy|terms)(/|$)"#, cls: .auth),
        RouteRule(pattern: #"^/reels/?$"#, cls: .reelsFeed, blockedBy: .igReels, redirect: "/"),
        RouteRule(pattern: #"^/reels/(audio|trending)(/|$)"#, cls: .reelsFeed, blockedBy: .igReels, redirect: "/"),
        RouteRule(pattern: #"^/reels/([A-Za-z0-9_-]+)/?$"#, cls: .reel, redirect: "/reel/$1/",
                  pinGroup: 1, rewrittenBy: .igReels, pinnedBy: .igReels),
        RouteRule(pattern: #"^/reel/([A-Za-z0-9_-]+)/?$"#, cls: .reel, pinGroup: 1, pinnedBy: .igReels),
        RouteRule(pattern: #"^/[^/]+/reel/([A-Za-z0-9_-]+)/?$"#, cls: .reel, pinGroup: 1, pinnedBy: .igReels),
        RouteRule(pattern: #"^/explore/?$"#, cls: .explore),
        RouteRule(pattern: #"^/popular(/|$)"#, cls: .explore),
        RouteRule(pattern: #"^/explore/search(/|$)"#, cls: .search),
        RouteRule(pattern: #"^/direct(/|$)"#, cls: .dm),
        RouteRule(pattern: #"^/stories(/|$)"#, cls: .stories),
        RouteRule(pattern: #"^/p/"#, cls: .post),
        RouteRule(pattern: #"^/[^/]+/p/"#, cls: .post),
        RouteRule(pattern: #"^/$"#, cls: .home, redirect: "/?variant=following",
                  rewrittenBy: .igFollowingFeed, unlessQuery: "variant"),
        RouteRule(pattern: #"^/[^/]"#, cls: .profile),
    ]

    static let x: [RouteRule] = [
        RouteRule(pattern: #"^/(i/flow|login|logout|signup|account|i/oauth2|oauth|sessions|session)(/|$)"#, cls: .auth),
        RouteRule(pattern: #"^/settings(/|$)"#, cls: .settings),
        RouteRule(pattern: #"^/home/?$"#, cls: .home),
        // Explore holds the search box, so it opens and `x.explore` empties it.
        RouteRule(pattern: #"^/explore(/|$)"#, cls: .explore),
        RouteRule(pattern: #"^/i/trends(/|$)"#, cls: .explore, blockedBy: .xExplore, redirect: "/home"),
        RouteRule(pattern: #"^/search(/|$)"#, cls: .search),
        RouteRule(pattern: #"^/(messages|i/chat)(/|$)"#, cls: .dm),
        RouteRule(pattern: #"^/notifications(/|$)"#, cls: .notifications),
        RouteRule(pattern: #"^/(compose|intent)/"#, cls: .compose),
        RouteRule(pattern: #"^/[^/]+/status/(\d+)/(video|photo)/\d+"#, cls: .media, pinGroup: 1, pinnedBy: .xImmersive),
        // The signed-in player, seen live 2026-12-23. Its path keeps the first video's id while the pager moves on.
        RouteRule(pattern: #"^/[^/]+/status/(\d+)/media[Vv]iewer/?$"#, cls: .media, pinGroup: 1, pinnedBy: .xImmersive),
        RouteRule(pattern: #"^/i/(videos|video)/(\d+)"#, cls: .media, pinGroup: 2, pinnedBy: .xImmersive),
        RouteRule(pattern: #"^/[^/]+/status/\d+"#, cls: .post),
        RouteRule(pattern: #"^/i/(bookmarks|lists|communities|user)(/|$)"#, cls: .profile),
        // X's own pages, sign-in steps among them. Unknown ones get no filters.
        RouteRule(pattern: #"^/i(/|$)"#, cls: .other),
        RouteRule(pattern: #"^/[^/]"#, cls: .profile),
    ]
}
