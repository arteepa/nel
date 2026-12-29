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
