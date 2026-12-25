import Foundation

public enum Site: String, CaseIterable, Codable, Sendable, Identifiable {
    case instagram, x

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .instagram: "Instagram"
        case .x: "X"
        }
    }

    public var homeURL: URL {
        switch self {
        case .instagram: URL(string: "https://www.instagram.com/")!
        case .x: URL(string: "https://x.com/home")!
        }
    }

    /// Identifies the site's persistent website data store. Changing a value signs the user out.
    public var dataStoreID: UUID {
        switch self {
        case .instagram: UUID(uuidString: "6B0E3C52-7D0A-4E0B-9C55-1F2A8D4E9A01")!
        case .x: UUID(uuidString: "A94D17F6-2C3B-4B7E-8E61-5D0C7B3F2E02")!
        }
    }

    public var appHosts: Set<String> {
        switch self {
        case .instagram: ["www.instagram.com", "instagram.com"]
        case .x: ["x.com", "twitter.com", "mobile.x.com", "mobile.twitter.com"]
        }
    }

    public var authHosts: Set<String> {
        switch self {
        case .instagram: ["www.facebook.com", "m.facebook.com"]
        case .x: []
        }
    }

    public static func owning(host: String) -> Site? {
        let host = host.lowercased()
        return allCases.first { $0.appHosts.contains(host) }
    }
}
