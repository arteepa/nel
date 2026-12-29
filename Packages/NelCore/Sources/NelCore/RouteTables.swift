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

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case pattern, cls, blockedBy, redirect, pinGroup, rewrittenBy, unlessQuery, pinnedBy
    }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pattern = try c.decode(String.self, forKey: .pattern)
        cls = try c.decode(RouteClass.self, forKey: .cls)
        blockedBy = try c.decodeIfPresent(FilterID.self, forKey: .blockedBy)
        redirect = try c.decodeIfPresent(String.self, forKey: .redirect)
        pinGroup = try c.decodeIfPresent(Int.self, forKey: .pinGroup)
        rewrittenBy = try c.decodeIfPresent(FilterID.self, forKey: .rewrittenBy)
        unlessQuery = try c.decodeIfPresent(String.self, forKey: .unlessQuery)
        pinnedBy = try c.decodeIfPresent(FilterID.self, forKey: .pinnedBy)
    }
}

/// Sign-in, settings and message routes, and the pages of X's own that nobody has classified. Always matched
/// before the file's routes, so no file can give these pages another class, block them or redirect them.
enum ProtectedRoutes {
    static func routes(for site: Site) -> [RouteRule] {
        switch site {
        case .instagram: [
            RouteRule(pattern: #"^/(accounts|challenge|auth_platform|oauth|consent|legal|privacy|terms)(/|$)"#, cls: .auth),
            RouteRule(pattern: #"^/direct(/|$)"#, cls: .dm),
        ]
        case .x: [
            RouteRule(pattern: #"^/(i/flow|login|logout|signup|account|i/oauth2|oauth|sessions|session)(/|$)"#, cls: .auth),
            RouteRule(pattern: #"^/settings(/|$)"#, cls: .settings),
            RouteRule(pattern: #"^/(messages|i/chat)(/|$)"#, cls: .dm),
            // X serves new sign-in steps under /i (/i/jf/onboarding/web), so an unknown /i page gets no filters.
            // The lookahead lists the ones the file may classify. A new one needs a new version of the app.
            RouteRule(pattern: #"^/i(?!/(bookmarks|lists|communities|user|trends)(/|$)|/(status|videos?)/\d)(/|$)"#, cls: .other),
        ]
        // Profiles start with "/@", so a plain first segment is never somebody's name.
        case .tiktok: [
            RouteRule(pattern: #"^/(login|signup|logout|passport|auth|oauth|legal|verify|captcha)(/|$)"#, cls: .auth),
            RouteRule(pattern: #"^/(setting|settings|coin|recharge|feedback)(/|$)"#, cls: .settings),
            RouteRule(pattern: #"^/(inbox|messages)(/|$)"#, cls: .dm),
        ]
        }
    }
}
