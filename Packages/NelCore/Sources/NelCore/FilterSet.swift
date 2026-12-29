import Foundation

/// What this version of `engine.js` can do.
public enum Engine {
    public static let level = 1
    /// Keep in step with `BEHAVIORS` in `engine.js`.
    public static let behaviors: Set<String> = ["pinPager", "preferFollowing", "quietVideos", "landing", "skipStoryAds"]

    /// A rule written for a later version is left out by itself, so the rest of the file still works.
    static func canRun(_ rule: FilterRule) -> Bool {
        guard rule.unknownKeys.isEmpty, rule.engine ?? 1 <= level else { return false }
        if let behavior = rule.behavior, !behaviors.contains(behavior) { return false }
        if case .classes(let names) = rule.on { return names.allSatisfy { RouteClass(rawValue: $0) != nil } }
        return true
    }
}

/// A validated, usable set of filters. Everything that depends on rules, routes or the catalog takes one of these.
public struct FilterSet: Equatable, Sendable {
    /// The file that ships with the app. A broken one is a programming error, covered by tests.
    public static let bundled: FilterSet = {
        do {
            guard let url = Bundle.module.url(forResource: "filters", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return FilterSet(file: try FilterValidator.validate(Data(contentsOf: url)))
        } catch {
            fatalError("Bundled filters.json: \(error)")
        }
    }()

    public let version: Int
    private let contents: [Site: Contents]

    private struct Contents: Equatable, Sendable {
        let filters: [FilterInfo]
        let routes: [CompiledRoute]
        let rules: [FilterRule]
    }

    /// Drops rules this engine cannot run and routes whose pattern does not compile, and puts the protected
    /// routes first. Expects a file that `FilterValidator` accepted.
    public init(file: FilterFile) {
        version = file.version
        contents = Dictionary(uniqueKeysWithValues: Site.allCases.map { site in
            let data = file.sites[site.rawValue]
            return (site, Contents(
                filters: (data?.filters ?? []).map { FilterInfo($0, site: site) },
                routes: (ProtectedRoutes.routes(for: site) + (data?.routes ?? [])).compactMap(CompiledRoute.init),
                rules: (data?.rules ?? []).filter(Engine.canRun)))
        })
    }

    /// In the order Settings shows them.
    public func filters(for site: Site) -> [FilterInfo] { contents[site]!.filters }

    /// Protected routes first, then the file's. First match wins; no match means `.other`.
    public func routes(for site: Site) -> [RouteRule] { compiledRoutes(for: site).map(\.rule) }

    public func rules(for site: Site) -> [FilterRule] { contents[site]!.rules }

    func compiledRoutes(for site: Site) -> [CompiledRoute] { contents[site]!.routes }

    func info(for id: FilterID) -> FilterInfo? {
        Site.allCases.lazy.flatMap(filters(for:)).first { $0.id == id }
    }
}

/// Compiled once per `FilterSet`, so a new set never sees the patterns of an old one.
struct CompiledRoute: Equatable, Sendable {
    let rule: RouteRule
    let regex: NSRegularExpression

    init?(_ rule: RouteRule) {
        guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { return nil }
        self.rule = rule
        self.regex = regex
    }

    static func == (a: Self, b: Self) -> Bool { a.rule == b.rule }
}
