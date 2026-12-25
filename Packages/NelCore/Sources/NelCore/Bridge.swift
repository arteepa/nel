import Foundation

public struct BridgeConfig: Codable, Equatable, Sendable {
    public let v: Int
    public let site: String
    public let enabled: [String]
    public let routes: [RouteRule]
    public let home: String
    public let debug: Bool

    /// Filters belonging to another site are ignored.
    public init(site: Site, enabled: Set<FilterID>, debug: Bool, filters: FilterSet = .bundled) {
        v = 1
        self.site = site.rawValue
        self.enabled = enabled.intersection(filters.filters(for: site).map(\.id)).map(\.rawValue).sorted()
        routes = filters.routes(for: site)
        home = site.homeURL.path()
        self.debug = debug
    }
}

public enum BridgeMessage: Equatable, Sendable {
    case ready(path: String)
    case route(path: String, cls: RouteClass, blocked: Bool)
    case tripped(path: String, reason: String, rule: String?)
    case behavior(id: String, ok: Bool)
    case stats([String: Int])

    private static let maxLength = 256
    private static let reasons: Set<String> = ["emptyMain", "ruleError", "guard"]

    /// Nil for anything that is not exactly one of the five message shapes.
    public init?(body: Any) {
        guard let dict = body as? [String: Any], Self.int(dict["v"]) == 1, let type = dict["type"] as? String else { return nil }
        func hasOnly(_ keys: Set<String>) -> Bool { Set(dict.keys).subtracting(["v", "type"]).isSubset(of: keys) }

        switch type {
        case "ready":
            guard hasOnly(["path"]), let path = Self.path(dict["path"]) else { return nil }
            self = .ready(path: path)
        case "route":
            guard hasOnly(["path", "cls", "blocked"]), let path = Self.path(dict["path"]),
                  let cls = Self.string(dict["cls"]).flatMap(RouteClass.init(rawValue:)),
                  let blocked = Self.bool(dict["blocked"]) else { return nil }
            self = .route(path: path, cls: cls, blocked: blocked)
        case "tripped":
            guard hasOnly(["path", "reason", "rule"]), let path = Self.path(dict["path"]),
                  let reason = Self.string(dict["reason"]), Self.reasons.contains(reason) else { return nil }
            var rule: String?
            if let value = dict["rule"], !(value is NSNull) {
                guard let id = Self.string(value) else { return nil }
                rule = id
            }
            self = .tripped(path: path, reason: reason, rule: rule)
        case "behavior":
            guard hasOnly(["id", "ok"]), let id = Self.string(dict["id"]), let ok = Self.bool(dict["ok"]) else { return nil }
            self = .behavior(id: id, ok: ok)
        case "stats":
            guard hasOnly(["counts"]), let raw = dict["counts"] as? [String: Any] else { return nil }
            var counts: [String: Int] = [:]
            for (key, value) in raw {
                guard key.count <= Self.maxLength, let n = Self.int(value), n >= 0 else { return nil }
                counts[key] = n
            }
            self = .stats(counts)
        default:
            return nil
        }
    }

    private static func string(_ value: Any?) -> String? {
        guard let s = value as? String, s.count <= maxLength else { return nil }
        return s
    }

    /// A pathname: the script must never send a query string or fragment.
    private static func path(_ value: Any?) -> String? {
        guard let s = string(value), s.hasPrefix("/"), !s.contains("?"), !s.contains("#") else { return nil }
        return s
    }

    // NSNumber bridges freely between Bool and Int, so check which one the page really sent.
    private static func isBoolean(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    private static func bool(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, isBoolean(n) else { return nil }
        return n.boolValue
    }

    private static func int(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, !isBoolean(n) else { return nil }
        return Int(exactly: n.doubleValue)
    }
}
