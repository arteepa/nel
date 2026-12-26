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

    static func all(for site: Site) -> [RouteCase] {
        switch site {
        case .instagram: instagram
        case .x: x
        case .tiktok: tiktok
        }
    }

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
        .init("/explore", .explore), .init("/explore/", .explore),
        .init("/explore/tabs/for-you", .explore), .init("/explore?x=1", .explore),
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

    /// Blocked pages go to Following, which is TikTok's `homeURL`.
    static let tiktok: [RouteCase] = [
        .init("/", .reelsFeed, .block), .init("", .reelsFeed, .block), .init("/?lang=es", .reelsFeed, .block),
        .init("/foryou", .reelsFeed, .block), .init("/foryou/", .reelsFeed, .block), .init("/foryou?lang=es", .reelsFeed, .block),
        .init("/friends", .reelsFeed, .block),
        .init("/foryoufan", .other), .init("/friendship", .other),
        .init("/following", .home), .init("/following/", .home), .init("/following?lang=es", .home), .init("/followingfan", .other),
        .init("/explore", .explore, .block), .init("/discover", .explore, .block), .init("/discover/arts", .explore, .block),
        .init("/channel/cats", .explore, .block), .init("/topics/comedy", .explore, .block), .init("/trending", .explore, .block),
        .init("/shortdrama", .explore, .block), .init("/shop", .explore, .block), .init("/shop/a/1", .explore, .block),
        .init("/exploreabc", .other), .init("/shopping", .other),
        .init("/live", .explore, .block), .init("/live/gaming", .explore, .block), .init("/livefoo", .other),
        .init("/search", .search), .init("/search?q=cats", .search), .init("/search/user?q=cats", .search), .init("/searchlight", .other),
        .init("/@a/video/123", .media, pin: "video:123"), .init("/@a/video/123?lang=es", .media, pin: "video:123"),
        .init("/@some.one_1/photo/123", .media, pin: "video:123"),
        .init("/@a/live", .post), .init("/@a/live/", .post), .init("/@a/livefoo", .profile),
        .init("/@a", .profile), .init("/@a/", .profile), .init("/@a/video", .profile), .init("/@a/playlist/x-1", .profile),
        // Names that look like the site's own pages.
        .init("/@login", .profile), .init("/@live", .profile), .init("/@foryou", .profile), .init("/@inbox", .profile),
        .init("/tag/x", .profile), .init("/music/x-1", .profile), .init("/profile", .profile), .init("/place/x-1", .profile),
        .init("/question/x-1", .profile), .init("/collection/x-1", .profile), .init("/tagged", .other),
        .init("/login", .auth), .init("/login/phone-or-email", .auth), .init("/login?redirect_url=%2Fforyou", .auth),
        .init("/signup", .auth), .init("/logout", .auth), .init("/passport/web/x", .auth), .init("/auth/authorize", .auth),
        .init("/oauth/authorize", .auth), .init("/legal/terms-of-service", .auth), .init("/verify", .auth), .init("/captcha", .auth),
        .init("/loginfan", .other), .init("/authors", .other),
        .init("/setting", .settings), .init("/settings/x", .settings), .init("/coin", .settings), .init("/recharge", .settings),
        .init("/feedback", .settings), .init("/settingsfan", .other),
        .init("/inbox", .dm), .init("/messages", .dm), .init("/messages/1", .dm), .init("/inboxfan", .other),
        .init("/t/ZMabc/", .other),
    ]
}
