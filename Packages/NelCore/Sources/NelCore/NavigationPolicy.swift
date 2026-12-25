import Foundation

public enum NavDecision: Equatable, Sendable {
    case allow
    case cancel
    case redirect(URL)
    case reloadInPlace(URL)
    case openExternally(URL)
    case switchSite(Site, URL)
    case notice(String)
}

public struct NavRequest: Sendable {
    public let url: URL
    public let isMainFrame: Bool
    public let isUserTap: Bool
    public let opensNewWindow: Bool
    public let currentURL: URL?

    public init(url: URL, isMainFrame: Bool, isUserTap: Bool, opensNewWindow: Bool, currentURL: URL?) {
        self.url = url
        self.isMainFrame = isMainFrame
        self.isUserTap = isUserTap
        self.opensNewWindow = opensNewWindow
        self.currentURL = currentURL
    }
}

public struct NavigationPolicy {
    private static let storeHosts: Set<String> = ["apps.apple.com", "itunes.apple.com", "play.google.com"]
    private static let ssoHosts: Set<String> = ["accounts.google.com", "appleid.apple.com"]
    private static let compiled: [Site: [(rule: RouteRule, regex: NSRegularExpression)]] =
        Dictionary(uniqueKeysWithValues: Site.allCases.map { site in
            // Patterns are constants covered by tests, so a failure here is a programming error.
            (site, routeTable(for: site).map { ($0, try! NSRegularExpression(pattern: $0.pattern)) })
        })

    private let site: Site
    private let enabled: Set<FilterID>

    public init(site: Site, enabled: Set<FilterID>) {
        self.site = site
        self.enabled = enabled
    }

    /// First match wins; no match means `.other`.
    public static func routeTable(for site: Site) -> [RouteRule] {
        switch site {
        case .instagram: RouteTables.instagram
        case .x: RouteTables.x
        }
    }

    /// `.other` for any URL that is not on one of the site's own hosts.
    public func classify(_ url: URL) -> RouteClass {
        match(url)?.rule.cls ?? .other
    }

    public func isBlocked(_ url: URL) -> Bool {
        match(url).map { isOn($0.rule.blockedBy) } ?? false
    }

    /// For full navigations. Blocked and rewritten routes never reach the network.
    public func decide(_ r: NavRequest) -> NavDecision {
        switch r.url.scheme?.lowercased() {
        case "http", "https": break
        case "about", "blob", "data": return r.opensNewWindow ? .cancel : .allow
        default: return .cancel
        }
        if !r.isMainFrame && !r.opensNewWindow { return .allow }

        let host = r.url.host()?.lowercased() ?? ""
        if Self.storeHosts.contains(host) { return .cancel }
        if Self.ssoHosts.contains(host) { return .notice("sso") }

        if site.appHosts.contains(host) {
            let url = Self.canonical(r.url, for: site)
            if let m = match(url) {
                if isOn(m.rule.blockedBy) {
                    // Already on the target: stay there. Allowing would load the blocked page.
                    let target = destination(m)
                    return target == r.currentURL ? .cancel : .redirect(target)
                }
                if isOn(m.rule.rewrittenBy), !hasQuery(m.rule.unlessQuery, in: url) {
                    let target = destination(m)
                    if target != url { return .redirect(target) }
                }
            }
            let changesOrigin = url != r.url || r.currentURL?.host()?.lowercased() != host
            if r.opensNewWindow || (r.isUserTap && changesOrigin) { return .reloadInPlace(url) }
            return .allow
        }
        if site.authHosts.contains(host) { return r.opensNewWindow ? .reloadInPlace(r.url) : .allow }
        if let other = Site.owning(host: host) { return .switchSite(other, Self.canonical(r.url, for: other)) }
        return r.isUserTap || r.opensNewWindow ? .openExternally(r.url) : .cancel
    }

    /// For SPA changes seen through url KVO or a "route" message. Applies blocks and pins, never rewrites.
    public func decideSameDocument(from old: URL?, to new: URL) -> NavDecision {
        if let m = match(new), isOn(m.rule.blockedBy) { return .redirect(destination(m)) }
        if let old, let oldKey = pinKey(for: old), let newKey = pinKey(for: new), oldKey != newKey {
            return .reloadInPlace(old)
        }
        return .allow
    }

    /// "reel:<id>" or "video:<statusId>"; nil when the governing filter is off.
    public func pinKey(for url: URL) -> String? {
        guard let m = match(url), let group = m.rule.pinGroup, isOn(m.rule.pinnedBy),
              let id = m.group(group) else { return nil }
        return (m.rule.cls == .reel ? "reel:" : "video:") + id
    }

    // MARK: - Helpers

    private struct Match {
        let rule: RouteRule
        let path: String
        let result: NSTextCheckingResult

        func group(_ i: Int) -> String? {
            Range(result.range(at: i), in: path).map { String(path[$0]) }
        }
    }

    private func match(_ url: URL) -> Match? {
        guard let host = url.host()?.lowercased(), site.appHosts.contains(host) else { return nil }
        // Same string as `location.pathname`; `URL.path` would drop the trailing slash.
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath ?? ""
        let path = raw.isEmpty ? "/" : raw
        let range = NSRange(path.startIndex..., in: path)
        for (rule, regex) in Self.compiled[site] ?? [] {
            if let result = regex.firstMatch(in: path, range: range) {
                return Match(rule: rule, path: path, result: result)
            }
        }
        return nil
    }

    private func destination(_ m: Match) -> URL {
        guard var path = m.rule.redirect else { return site.homeURL }
        if let first = m.result.numberOfRanges > 1 ? m.group(1) : nil {
            path = path.replacingOccurrences(of: "$1", with: first)
        }
        return URL(string: path, relativeTo: site.homeURL)?.absoluteURL ?? site.homeURL
    }

    private func isOn(_ filter: FilterID?) -> Bool {
        filter.map(enabled.contains) ?? false
    }

    private func hasQuery(_ name: String?, in url: URL) -> Bool {
        guard let name else { return false }
        return URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.contains { $0.name == name } ?? false
    }

    private static func canonical(_ url: URL, for site: Site) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        c.scheme = "https"
        c.host = site.homeURL.host()
        c.port = nil
        if c.percentEncodedPath.isEmpty { c.percentEncodedPath = "/" }
        return c.url ?? url
    }
}

/// Breaks redirect loops with a site that keeps undoing a rewrite, block or pin.
public struct RedirectLimiter: Sendable {
    private static let window: TimeInterval = 10
    private static let limit = 2
    private var applied: [(target: String, at: Date)] = []

    public init() {}

    /// Records the redirect and returns true, or returns false once `target` was applied twice in the last 10 s.
    public mutating func shouldApply(_ target: URL, now: Date) -> Bool {
        applied.removeAll { now.timeIntervalSince($0.at) >= Self.window }
        let key = target.absoluteString
        guard applied.filter({ $0.target == key }).count < Self.limit else { return false }
        applied.append((key, now))
        return true
    }
}
