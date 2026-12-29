import Foundation

/// `filters.json`: rules, routes and the filter catalog of every site. Data only; see `docs/PLAN.md` section 17.
///
/// Keys this version does not know are refused, except on a rule, which `FilterSet` then leaves out on its own.
public struct FilterFile: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public let format: Int
    /// YYYYMMDDNN. Only goes up.
    public let version: Int
    /// Keyed by `Site.rawValue`. A site this version does not have is ignored.
    public let sites: [String: SiteFilters]

    public init(format: Int = currentFormat, version: Int, sites: [String: SiteFilters]) {
        self.format = format
        self.version = version
        self.sites = sites
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case format, version, sites }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        // A site this version does not have may use route classes or keys it does not know either. It is
        // never used, so what cannot be read is left out instead of costing the whole file.
        let all = try c.nestedContainer(keyedBy: AnyKey.self, forKey: .sites)
        var sites: [String: SiteFilters] = [:]
        for key in all.allKeys {
            if Site(rawValue: key.stringValue) != nil {
                sites[key.stringValue] = try all.decode(SiteFilters.self, forKey: key)
            } else if let contents = try? all.decode(SiteFilters.self, forKey: key) {
                sites[key.stringValue] = contents
            }
        }
        self.sites = sites
    }
}

public struct SiteFilters: Codable, Equatable, Sendable {
    /// In the order Settings shows them.
    public let filters: [FilterEntry]
    /// First match wins, after the app's protected routes.
    public let routes: [RouteRule]
    public let rules: [FilterRule]

    public init(filters: [FilterEntry], routes: [RouteRule], rules: [FilterRule]) {
        self.filters = filters
        self.routes = routes
        self.rules = rules
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case filters, routes, rules }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filters = try c.decode([FilterEntry].self, forKey: .filters)
        routes = try c.decode([RouteRule].self, forKey: .routes)
        rules = try c.decode([FilterRule].self, forKey: .rules)
    }
}

/// One switch in Settings. Texts are keyed by language code.
public struct FilterEntry: Codable, Equatable, Sendable {
    public let id: String
    public let `default`: Bool
    public let title: [String: String]
    public let detail: [String: String]

    public init(id: String, default: Bool, title: [String: String], detail: [String: String]) {
        self.id = id
        self.default = `default`
        self.title = title
        self.detail = detail
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, `default`, title, detail }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        `default` = try c.decode(Bool.self, forKey: .default)
        title = try c.decode([String: String].self, forKey: .title)
        detail = try c.decode([String: String].self, forKey: .detail)
    }
}

/// One thing to hide, or one behaviour to run. What the keys do is in `docs/PLAN.md` section 5 and `engine.js`.
public struct FilterRule: Codable, Equatable, Sendable {
    /// Where a rule applies. Class names stay strings, so that one this version lacks costs only its rule.
    public enum Scope: Codable, Equatable, Sendable {
        /// "*": everywhere except sign-in, settings, messages and unknown pages.
        case everywhere
        case classes([String])

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let name = try? c.decode(String.self) {
                guard name == "*" else {
                    throw DecodingError.dataCorruptedError(in: c, debugDescription: "\"on\" is \"*\" or a list of route classes")
                }
                self = .everywhere
            } else {
                self = .classes(try c.decode([String].self))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .everywhere: try c.encode("*")
            case .classes(let names): try c.encode(names)
            }
        }
    }

    public let id: String
    public let filter: FilterID
    public let on: Scope
    public let css: [String]?
    public let match: String?
    public let up: String?
    public let unless: String?
    public let text: [String]?
    public let maxArticles: Int?
    public let curtain: [String]?
    public let behavior: String?
    /// The lowest `Engine.level` that can run the rule. Absent means 1.
    public let engine: Int?
    /// For people editing the file: what the rule is for, and whether it was seen working on a signed-in
    /// page or is a guess. Never sent to the page.
    public let note: String?
    /// Keys in the file that this version does not know, sorted. `FilterSet` leaves such a rule out.
    public let unknownKeys: [String]

    public init(id: String, filter: FilterID, on: Scope, css: [String]? = nil, match: String? = nil, up: String? = nil,
                unless: String? = nil, text: [String]? = nil, maxArticles: Int? = nil, curtain: [String]? = nil,
                behavior: String? = nil, engine: Int? = nil, note: String? = nil) {
        self.id = id
        self.filter = filter
        self.on = on
        self.css = css
        self.match = match
        self.up = up
        self.unless = unless
        self.text = text
        self.maxArticles = maxArticles
        self.curtain = curtain
        self.behavior = behavior
        self.engine = engine
        self.note = note
        unknownKeys = []
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, filter, on, css, match, up, unless, text, maxArticles, curtain, behavior, engine, note
    }

    public init(from decoder: Decoder) throws {
        unknownKeys = try decoder.unknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        filter = try c.decode(FilterID.self, forKey: .filter)
        on = try c.decode(Scope.self, forKey: .on)
        css = try c.decodeIfPresent([String].self, forKey: .css)
        match = try c.decodeIfPresent(String.self, forKey: .match)
        up = try c.decodeIfPresent(String.self, forKey: .up)
        unless = try c.decodeIfPresent(String.self, forKey: .unless)
        text = try c.decodeIfPresent([String].self, forKey: .text)
        maxArticles = try c.decodeIfPresent(Int.self, forKey: .maxArticles)
        curtain = try c.decodeIfPresent([String].self, forKey: .curtain)
        behavior = try c.decodeIfPresent(String.self, forKey: .behavior)
        engine = try c.decodeIfPresent(Int.self, forKey: .engine)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }

    /// Fails for a rule with unknown keys: written without them it would look like one this version can run.
    public func encode(to encoder: Encoder) throws {
        guard unknownKeys.isEmpty else {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath,
                                                         debugDescription: "Rule \(id) has unknown keys: \(unknownKeys)"))
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(filter, forKey: .filter)
        try c.encode(on, forKey: .on)
        try c.encodeIfPresent(css, forKey: .css)
        try c.encodeIfPresent(match, forKey: .match)
        try c.encodeIfPresent(up, forKey: .up)
        try c.encodeIfPresent(unless, forKey: .unless)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(maxArticles, forKey: .maxArticles)
        try c.encodeIfPresent(curtain, forKey: .curtain)
        try c.encodeIfPresent(behavior, forKey: .behavior)
        try c.encodeIfPresent(engine, forKey: .engine)
        try c.encodeIfPresent(note, forKey: .note)
    }

    /// What the page script gets: the rule without the keys that are only for the app and for people.
    var forPage: FilterRule {
        FilterRule(id: id, filter: filter, on: on, css: css, match: match, up: up, unless: unless, text: text,
                   maxArticles: maxArticles, curtain: curtain, behavior: behavior)
    }
}

// MARK: - Unknown keys

private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Decoder {
    /// Keys of the current object that are not cases of `known`, sorted.
    func unknownKeys<K: CodingKey & CaseIterable>(_ known: K.Type) throws -> [String] {
        let names = Set(K.allCases.map(\.stringValue))
        return try container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).filter { !names.contains($0) }.sorted()
    }

    func refuseUnknownKeys<K: CodingKey & CaseIterable>(_ known: K.Type) throws {
        guard let key = try unknownKeys(known).first else { return }
        throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Unknown key \"\(key)\""))
    }
}
