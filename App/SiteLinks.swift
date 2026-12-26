import Foundation
import NelCore

enum SiteLinks {
    static func searchX(_ text: String) -> URL? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, var parts = URLComponents(string: "https://x.com/search") else { return nil }
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "f", value: "user")]
        // URLComponents leaves "+" alone, but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// Other addresses the sites use in shared links; the paths are the same as on the main host, except on `shortHosts`.
    private static let aliases: [String: Site] = [
        "instagr.am": .instagram, "www.instagr.am": .instagram, "m.instagram.com": .instagram,
        "www.x.com": .x, "www.twitter.com": .x,
        "vm.tiktok.com": .tiktok, "vt.tiktok.com": .tiktok,
    ]

    /// TikTok's share links: a bare code, which should live under `/t/` on the main host. Unverified on the real site.
    private static let shortHosts: Set<String> = ["vm.tiktok.com", "vt.tiktok.com"]

    /// The first Instagram, X or TikTok link in pasted text, which may have other words around it.
    static func target(in text: String) -> (site: Site, url: URL)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()),
                  let host = url.host()?.lowercased(), let site = Site.owning(host: host) ?? aliases[host],
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { continue }
            parts.scheme = "https"
            parts.host = site.homeURL.host()
            parts.port = nil
            parts.user = nil
            parts.password = nil
            if shortHosts.contains(host) { parts.percentEncodedPath = "/t" + parts.percentEncodedPath }
            if let clean = parts.url { return (site, clean) }
        }
        return nil
    }

    #if DEBUG
    /// For integration checks: accepts only https addresses on the sites' own hosts.
    static func debugTarget(_ text: String) -> (site: Site, url: URL)? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host(), let site = Site.owning(host: host) else { return nil }
        return (site, url)
    }
    #endif
}

extension Site {
    /// Where to go when the site refuses to open signed out.
    var signInURL: URL? {
        self == .x ? URL(string: "https://x.com/i/flow/login") : nil
    }
}
