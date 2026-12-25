import Foundation
@testable import NelCore

/// What a full, untapped navigation to `path` does with every filter on, and what it classifies as.
struct RouteCase {
    enum Outcome { case allow, block, rewrite(String) }
    let path: String
    let cls: RouteClass
    let outcome: Outcome
    let pin: String?

    init(_ path: String, _ cls: RouteClass, _ outcome: Outcome = .allow, pin: String? = nil) {
        self.path = path
        self.cls = cls
        self.outcome = outcome
        self.pin = pin
    }

    static func all(for site: Site) -> [RouteCase] { site == .instagram ? instagram : x }

    static let instagram: [RouteCase] = [
        .init("/accounts/login/", .auth), .init("/accounts/login/?next=%2Freels%2F", .auth),
        .init("/accounts", .auth), .init("/accounts/onetap/", .auth),
        .init("/challenge/abc/", .auth), .init("/auth_platform/codeentry/", .auth),
        .init("/oauth/authorize", .auth), .init("/consent/", .auth), .init("/legal/terms/", .auth),
        .init("/privacy/policy/", .auth), .init("/terms", .auth),
        .init("/accountsfan/", .profile), .init("/termsofart/", .profile),
        .init("/reels/", .reelsFeed, .block), .init("/reels", .reelsFeed, .block),
        .init("/reels/?hl=es", .reelsFeed, .block),
        .init("/reels/audio/123/", .reelsFeed, .block), .init("/reels/audio", .reelsFeed, .block),
        .init("/reels/trending/", .reelsFeed, .block),
        .init("/reels/C_a-1/", .reel, .rewrite("/reel/C_a-1/"), pin: "reel:C_a-1"),
        .init("/reels/Cxyz", .reel, .rewrite("/reel/Cxyz/"), pin: "reel:Cxyz"),
        .init("/reels/Cxyz/?igsh=1", .reel, .rewrite("/reel/Cxyz/"), pin: "reel:Cxyz"),
        .init("/reel/Cxyz/", .reel, pin: "reel:Cxyz"), .init("/reel/Cxyz", .reel, pin: "reel:Cxyz"),
        .init("/reel/Cxyz/?igsh=1", .reel, pin: "reel:Cxyz"),
        .init("/someone/reel/Cxyz/", .reel, pin: "reel:Cxyz"),
        .init("/someone/reels/", .profile), .init("/reelsfan/", .profile),
        .init("/explore/", .explore), .init("/explore", .explore),
        .init("/popular/", .explore), .init("/popular/cats/", .explore), .init("/popularguy/", .profile),
        .init("/explore/search/", .search), .init("/explore/search/keyword/?q=a", .search),
        .init("/explore/search", .search),
        .init("/explore/people/", .profile), .init("/explore/tags/cats/", .profile),
        .init("/direct/inbox/", .dm), .init("/direct/t/123/", .dm), .init("/direct", .dm),
        .init("/stories/someone/1/", .stories), .init("/stories/highlights/1/", .stories),
        .init("/p/Cabc/", .post), .init("/someone/p/Cabc/", .post), .init("/p/Cabc/?img_index=2", .post),
        .init("/", .home, .rewrite("/?variant=following")), .init("", .home, .rewrite("/?variant=following")),
        .init("/?hl=es", .home, .rewrite("/?variant=following")),
        .init("/?variant=following", .home), .init("/?variant=home", .home),
        .init("/someone/", .profile), .init("/someone", .profile), .init("/some.one_1/tagged/", .profile),
        .init("/caf%C3%A9/", .profile),
    ]

    static let x: [RouteCase] = [
        .init("/i/flow/login", .auth), .init("/i/flow/signup", .auth), .init("/login", .auth),
        .init("/login/error?a=1", .auth), .init("/logout", .auth), .init("/signup", .auth),
        .init("/account/access", .auth), .init("/i/oauth2/authorize?x=1", .auth), .init("/oauth/authorize", .auth),
        .init("/sessions/new", .auth), .init("/session", .auth), .init("/loginfan", .profile),
        .init("/settings", .settings), .init("/settings/account", .settings), .init("/settingsfan", .profile),
        .init("/home", .home), .init("/home/", .home), .init("/home?x=1", .home), .init("/homefan", .profile),
        .init("/explore", .explore, .block), .init("/explore/", .explore, .block),
        .init("/explore/tabs/for-you", .explore, .block), .init("/explore?x=1", .explore, .block),
        .init("/i/trends", .explore, .block), .init("/i/trends/1", .explore, .block),
        .init("/explorer", .profile),
        .init("/search", .search), .init("/search?q=cats&f=user", .search), .init("/search/", .search),
        .init("/searchlight", .profile),
        .init("/messages", .dm), .init("/messages/1-2", .dm), .init("/i/chat", .dm), .init("/i/chat/1", .dm),
        .init("/notifications", .notifications), .init("/notifications/mentions", .notifications),
        .init("/compose/post", .compose), .init("/intent/post?text=a", .compose), .init("/intent/follow", .compose),
        .init("/a/status/12/video/1", .media, pin: "video:12"), .init("/a/status/12/photo/2", .media, pin: "video:12"),
        .init("/a/status/12/photo/2?s=20", .media, pin: "video:12"),
        // The signed-in player, seen live 2026-12-23. Its path keeps the first video's id while the pager moves on.
        .init("/a/status/12/mediaViewer?currentTweet=34&currentTweetUser=b", .media, pin: "video:12"),
        .init("/a/status/12/mediaviewer", .media, pin: "video:12"),
        .init("/i/videos/34", .media, pin: "video:34"), .init("/i/video/34", .media, pin: "video:34"),
        .init("/a/status/12", .post), .init("/a/status/12?s=20", .post), .init("/i/status/12", .post),
        .init("/a/status/12/likes", .post),
        .init("/someone", .profile), .init("/someone/with_replies", .profile), .init("/i/bookmarks", .profile),
        .init("/i/lists/1", .profile), .init("/i/communities/1", .profile), .init("/i/user/1", .profile),
        // X's own pages, sign-in steps among them. Unknown ones get no filters.
        .init("/i/jf/onboarding/web", .other), .init("/i/unknown", .other), .init("/i/", .other),
        .init("/i", .other), .init("/i/anything", .other), .init("/i/bookmarksfan", .other), .init("/i/videos", .other),
        .init("/i/status", .other), .init("/i/bookmarks/all", .profile), .init("/i/videos/123", .media, pin: "video:123"), .init("/ivan", .profile),
        .init("/", .other), .init("", .other),
    ]
}
