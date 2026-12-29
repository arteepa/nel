import Foundation

/// Decides whether a filters file may be used at all. The same check runs in the app and in CI.
///
/// This is the security boundary for downloaded files: it assumes a file that is correctly signed and hostile.
/// Such a file may still hide chosen things or make a page useless. It may not touch sign-in, settings
/// or messages, block or redirect messages, leave the site, click anything
/// but X's Following tab, or hang the app on a route pattern.
public enum FilterValidator {
    public enum Failure: Error, Equatable {
        /// Not JSON, a missing or unknown key, or a value of the wrong type. Says where.
        case malformed(String)
        case unsupportedFormat(Int)
        /// The file's size in bytes.
        case tooLarge(Int)
        case unknownSite(String)
        /// "filters", "routes" or "rules" of a site, or "text" of a rule.
        case tooMany(String, in: String)
        /// A key of a filter, rule or route. `in` is its id, or the route's pattern.
        case tooLong(String, in: String)
        /// A rule id, filter id, behaviour or route class that is not a plain name.
        case badID(String)
        case duplicateID(String)
        /// A rule or a route (by pattern) names a filter that is not in its site's catalog.
        case unknownFilter(String, in: String)
        /// A missing English text, a bad language code, an empty text or one with control characters.
        case badText(String, in: String)
        /// A rule with none of `css`, `match` and `behavior`.
        case emptyRule(String)
        /// `match` without `up`.
        case missingUp(String)
        /// `text`, `unless` or `maxArticles` without `match`.
        case needsMatch(String, in: String)
        case badMaxArticles(Int, in: String)
        /// A behaviour on a site or a route where it must not run.
        case behaviorNotAllowed(String, in: String)
        /// A rule names a route class that never gets rules from a file: sign-in, settings or messages.
        case protectedScope(String, in: String)
        /// A selector outside the syntax this app reads.
        case badSelector(String, in: String)
        /// A selector that would hide the page itself, or a whole region of it.
        case unsafeSelector(String, in: String)
        case badPattern(String)
        case badRedirect(String, in: String)
        case badPinGroup(Int, in: String)
        case badQueryName(String, in: String)
    }

    public static let maxBytes = 256 * 1024
    static let maxRules = 200, maxRoutes = 100, maxFilters = 50, maxLabels = 20
    static let maxID = 64, maxSelector = 300, maxLabel = 60, maxPattern = 200, maxRedirect = 200
    static let maxTitle = 60, maxDetail = 200, maxNote = 300, maxQueryName = 40

    /// Strict decode plus every limit. Throws on a security violation; returns the file otherwise.
    /// Rules this engine cannot run are not a failure: `FilterSet` leaves them out.
    ///
    /// A site may be missing: that does the same as an empty one, so refusing it would protect nothing.
    /// `nel-filters lint` does ask for every site.
    public static func validate(_ data: Data) throws -> FilterFile {
        guard data.count <= maxBytes else { throw Failure.tooLarge(data.count) }
        // Before the rest, so that a later format is named as such.
        let format = try decode(Header.self, from: data).format
        guard format == FilterFile.currentFormat else { throw Failure.unsupportedFormat(format) }
        let file = try decode(FilterFile.self, from: data)
        for (name, contents) in file.sites.sorted(by: { $0.key < $1.key }) {
            // A site this version does not have is never used, so its contents cannot matter here. Refusing
            // the file would only cut this version off from updates the day a site is added.
            guard let site = Site(rawValue: name) else {
                guard isName(name) else { throw Failure.unknownSite(name) }
                continue
            }
            try check(contents, site)
        }
        return file
    }

    // MARK: - Sites, filters, rules

    private static func check(_ contents: SiteFilters, _ site: Site) throws {
        for (key, count, limit) in [("filters", contents.filters.count, maxFilters), ("routes", contents.routes.count, maxRoutes),
                                    ("rules", contents.rules.count, maxRules)] where count > limit {
            throw Failure.tooMany(key, in: site.rawValue)
        }
        try checkIDs(contents.filters.map(\.id))
        try checkIDs(contents.rules.map(\.id))
        let catalog = Set(contents.filters.map(\.id))
        for entry in contents.filters {
            try check(entry.title, "title", maxTitle, in: entry.id)
            try check(entry.detail, "detail", maxDetail, in: entry.id)
        }
        for rule in contents.rules {
            guard catalog.contains(rule.filter.rawValue) else { throw Failure.unknownFilter(rule.filter.rawValue, in: rule.id) }
            try check(rule, site)
        }
        for route in contents.routes {
            for filter in [route.blockedBy, route.rewrittenBy, route.pinnedBy].compactMap({ $0?.rawValue }) where !catalog.contains(filter) {
                throw Failure.unknownFilter(filter, in: route.pattern)
            }
            try check(route, site)
        }
    }

    private static func checkIDs(_ ids: [String]) throws {
        var seen = Set<String>()
        for id in ids {
            guard isName(id) else { throw Failure.badID(id) }
            guard seen.insert(id).inserted else { throw Failure.duplicateID(id) }
        }
    }

    /// Ids end up in selectors, attribute values (separated by spaces) and object keys.
    private static func isName(_ s: String) -> Bool {
        let bytes = Array(s.utf8)
        guard let first = bytes.first, bytes.count <= maxID, isLetter(first) else { return false }
        return bytes.allSatisfy { isWord($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") }
    }

    private static func check(_ texts: [String: String], _ key: String, _ limit: Int, in id: String) throws {
        guard texts["en"] != nil else { throw Failure.badText("\(key).en", in: id) }
        for (language, text) in texts.sorted(by: { $0.key < $1.key }) {
            // "es", "pt-BR", "zh-Hant".
            guard language.utf8.count <= 16, language.wholeMatch(of: #/[a-z]{2,3}(-[A-Za-z0-9]{2,8})*/#) != nil,
                  isPlainText(text) else { throw Failure.badText("\(key).\(language)", in: id) }
            guard length(text) <= limit else { throw Failure.tooLong("\(key).\(language)", in: id) }
        }
    }

    /// UTF-16 units, as JavaScript counts. One `Character` can hold any number of combining marks.
    private static func length(_ s: String) -> Int { s.utf16.count }

    /// Not blank, one line, and nothing that reorders the text around it.
    private static func isPlainText(_ s: String) -> Bool {
        !s.allSatisfy(\.isWhitespace) && !hasControls(s)
    }

    private static func hasControls(_ s: String) -> Bool {
        s.unicodeScalars.contains { c in
            switch c.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: true
            default: (0x202A...0x202E).contains(c.value) || (0x2066...0x2069).contains(c.value)
            }
        }
    }

    private static func check(_ rule: FilterRule, _ site: Site) throws {
        if case .classes(let names) = rule.on, let bad = names.first(where: { !isName($0) }) { throw Failure.badID(bad) }
        if case .classes(let names) = rule.on, let name = names.first(where: { ["auth", "settings", "dm"].contains($0) }) {
            throw Failure.protectedScope(name, in: rule.id)
        }
        if let behavior = rule.behavior, !isName(behavior) { throw Failure.badID(behavior) }
        if let note = rule.note, length(note) > maxNote { throw Failure.tooLong("note", in: rule.id) }

        if let labels = rule.text {
            guard labels.count <= maxLabels else { throw Failure.tooMany("text", in: rule.id) }
            for label in labels {
                // An empty label would match every empty element.
                guard isPlainText(label) else { throw Failure.badText("text", in: rule.id) }
                guard length(label) <= maxLabel else { throw Failure.tooLong("text", in: rule.id) }
            }
        }
        if let n = rule.maxArticles, !(0...20).contains(n) { throw Failure.badMaxArticles(n, in: rule.id) }

        for s in rule.css ?? [] { try check(s, "css", .css, in: rule.id) }
        for s in rule.curtain ?? [] { try check(s, "curtain", .guarded, in: rule.id) }
        if let s = rule.up { try check(s, "up", .guarded, in: rule.id) }
        if let s = rule.match { try check(s, "match", nil, in: rule.id) }
        if let s = rule.unless { try check(s, "unless", nil, in: rule.id) }

        // What a rule must have depends on the engine, and `FilterSet` drops the rules of a later one. The
        // checks above hold for those too.
        if Engine.canRun(rule) {
            guard rule.match != nil || rule.behavior != nil || !(rule.css ?? []).isEmpty else { throw Failure.emptyRule(rule.id) }
            if rule.match != nil {
                guard rule.up != nil else { throw Failure.missingUp(rule.id) }
            } else if let key = [("text", rule.text != nil), ("unless", rule.unless != nil),
                                 ("maxArticles", rule.maxArticles != nil)].first(where: \.1)?.0 {
                throw Failure.needsMatch(key, in: rule.id)
            }
        }

        // The behaviours act on the page instead of hiding, so where they run is fixed here.
        let allowed: Bool = switch (rule.behavior, rule.on) {
        case ("preferFollowing", .classes(let names)): site == .x && names == ["home"]
        case ("pinPager", .classes(let names)): !names.isEmpty && Set(names).isSubset(of: ["reel", "media"])
        case ("landing", .classes(let names)): site == .instagram && names == ["home"]
        case ("skipStoryAds", .classes(let names)): site == .instagram && names == ["stories"]
        case ("preferFollowing", .everywhere), ("pinPager", .everywhere), ("landing", .everywhere), ("skipStoryAds", .everywhere): false
        default: true
        }
        guard allowed else { throw Failure.behaviorNotAllowed(rule.behavior ?? "", in: rule.id) }
    }

    private static func check(_ selector: String, _ key: String, _ use: Selector.Use?, in id: String) throws {
        guard length(selector) <= maxSelector else { throw Failure.tooLong(key, in: id) }
        guard !selector.unicodeScalars.contains(where: { "{};@\\<".unicodeScalars.contains($0) }), !selector.contains("/*"),
              !hasControls(selector), let parsed = Selector(selector) else { throw Failure.badSelector(selector, in: id) }
        if let use, !parsed.isSafeToHide(use) { throw Failure.unsafeSelector(selector, in: id) }
    }

    // MARK: - Routes

    private static func check(_ route: RouteRule, _ site: Site) throws {
        guard length(route.pattern) <= maxPattern else { throw Failure.tooLong("pattern", in: route.pattern) }
        guard RoutePattern.isCheap(route.pattern), let regex = try? NSRegularExpression(pattern: route.pattern) else {
            throw Failure.badPattern(route.pattern)
        }
        if let redirect = route.redirect {
            guard length(redirect) <= maxRedirect else { throw Failure.tooLong("redirect", in: route.pattern) }
            guard isSafeRedirect(redirect, site, captures: regex.numberOfCaptureGroups) else {
                throw Failure.badRedirect(redirect, in: route.pattern)
            }
        }
        if let group = route.pinGroup, !(1...9).contains(group) || group > regex.numberOfCaptureGroups {
            throw Failure.badPinGroup(group, in: route.pattern)
        }
        if let name = route.unlessQuery {
            guard (1...maxQueryName).contains(name.utf8.count), name.utf8.allSatisfy({ isWord($0) || $0 == UInt8(ascii: "-") }) else {
                throw Failure.badQueryName(name, in: route.pattern)
            }
        }
    }

    /// A plain path on the site, with an optional query. "$1" may stand for a whole path segment after the
    /// first, or be used in the query: "/$1" would become "//host" for a capture that starts with a slash.
    ///
    /// Nor may it lead to a protected page. A full load of a sign-out address is something a file must not
    /// be able to cause.
    private static func isSafeRedirect(_ redirect: String, _ site: Site, captures: Int) -> Bool {
        let parts = redirect.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts[0].hasPrefix("/") else { return false }
        let segments = parts[0].dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        for (i, segment) in segments.enumerated() {
            if segment.isEmpty, i == segments.count - 1 { continue }
            if segment == "$1", i > 0 { continue }
            guard !segment.isEmpty, segment != ".", segment != "..",
                  segment.utf8.allSatisfy({ isWord($0) || ".~-".utf8.contains($0) }) else { return false }
        }
        if parts.count == 2 {
            guard parts[1].replacing("$1", with: "").utf8.allSatisfy({ isWord($0) || ".~-=&%+,:/".utf8.contains($0) }) else { return false }
        }
        if redirect.contains("$1"), captures < 1 { return false }

        // Resolved the way NavigationPolicy does it.
        guard let url = URL(string: redirect.replacing("$1", with: "1"), relativeTo: site.homeURL)?.absoluteURL,
              url.scheme == "https", url.host() == site.homeURL.host() else { return false }
        let path = url.path(percentEncoded: true)
        return !ProtectedRoutes.routes(for: site).contains { path.range(of: $0.pattern, options: .regularExpression) != nil }
    }

    // MARK: - Decoding

    private struct Header: Decodable { let format: Int }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw Failure.malformed(describe(error))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        let (context, missing): (DecodingError.Context, CodingKey?) = switch error {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): (c, nil)
        case .keyNotFound(let key, let c): (c, key)
        @unknown default: (.init(codingPath: [], debugDescription: "\(error)"), nil)
        }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        let reason = missing.map { "Missing key \"\($0.stringValue)\"" } ?? context.debugDescription
        return path.isEmpty ? reason : "\(path): \(reason)"
    }
}

extension FilterValidator.Failure: CustomStringConvertible {
    /// One line, for the command-line tool and for logs.
    public var description: String {
        let text = switch self {
        case .malformed(let why): "malformed file: \(why)"
        case .unsupportedFormat(let n): "format \(n) is not supported"
        case .tooLarge(let n): "the file is \(n) bytes, over \(FilterValidator.maxBytes)"
        case .unknownSite(let name): "unknown site \"\(name)\""
        case .tooMany(let key, let id): "\(id): too many entries in \(key)"
        case .tooLong(let key, let id): "\(id): \(key) is too long"
        case .badID(let id): "\"\(id)\" is not a valid name"
        case .duplicateID(let id): "\(id) appears twice"
        case .unknownFilter(let filter, let id): "\(id): filter \"\(filter)\" is not in the site's catalog"
        case .badText(let key, let id): "\(id): \(key) is missing or not plain text"
        case .emptyRule(let id): "\(id): needs css, match or behavior"
        case .missingUp(let id): "\(id): match needs up"
        case .needsMatch(let key, let id): "\(id): \(key) needs match"
        case .badMaxArticles(let n, let id): "\(id): maxArticles \(n) is not in 0...20"
        case .behaviorNotAllowed(let name, let id): "\(id): \(name) may not run there"
        case .protectedScope(let name, let id): "\(id): rules may not run on \(name) pages"
        case .badSelector(let s, let id): "\(id): selector not allowed: \(s)"
        case .unsafeSelector(let s, let id): "\(id): selector could hide a page-level container: \(s)"
        case .badPattern(let s): "route pattern not allowed: \(s)"
        case .badRedirect(let s, let pattern): "\(pattern): redirect not allowed: \(s)"
        case .badPinGroup(let n, let pattern): "\(pattern): no capture group \(n) to pin"
        case .badQueryName(let s, let pattern): "\(pattern): bad unlessQuery \"\(s)\""
        }
        return String(text.map { $0.isNewline ? " " : $0 }.prefix(500))
    }
}

private func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
private func isDigit(_ c: UInt8) -> Bool { (48...57).contains(c) }
private func isWord(_ c: UInt8) -> Bool { isLetter(c) || isDigit(c) || c == UInt8(ascii: "_") }

// MARK: - Selectors

/// A selector list, read in full. Anything outside this subset of CSS is refused, so that what is checked here
/// is what the browser sees: ASCII outside quotes, no escapes, no namespaces, no `&`, no pseudo-elements, and
/// only the functional pseudo-classes below.
private struct Selector {
    enum Use {
        /// Tier 1: a style rule hides every match, with no check of what is inside.
        case css
        /// `up`, which the engine checks at run time, and `curtain`, which it lifts after a few seconds.
        case guarded
    }

    enum Simple {
        case name // #id or .class
        case attribute(name: String, op: String?, value: String)
        case pseudo(String, [Complex])
    }
    struct Compound {
        var type: String?
        var simples: [Simple] = []
    }
    /// Compounds from left to right, each with the combinator before it.
    typealias Complex = [(combinator: Character?, compound: Compound)]

    let list: [Complex]

    init?(_ text: String) {
        var parser = Parser(text)
        guard let list = parser.list(relative: false), parser.atEnd else { return nil }
        self.list = list
    }

    // MARK: What may be hidden

    /// As in `isSafeSubject` in `engine.js`.
    private static let forbiddenTypes: Set<String> = ["html", "body", "main", "nav", "form", "input", "textarea", "select", "*"]
    private static let containers: Set<String> = ["html", "body", "main"]
    /// Pseudo-classes that can stand for any element, or for <html>.
    private static let opaque: Set<String> = ["is", "where", "root", "scope", "host"]
    /// Elements pages are built of, as opposed to things on a page.
    private static let generic: Set<String> = ["div", "section", "span", "aside", "header", "footer", "ul", "ol", "center"]

    func isSafeToHide(_ use: Use) -> Bool { list.allSatisfy { Self.isSafe($0, use) } }

    private static func isSafe(_ selector: Complex, _ use: Use) -> Bool {
        guard let subject = selector.last?.compound else { return false }

        // 1. What the engine refuses: page-level elements and editable ones as the subject, by whatever name.
        if let type = subject.type, forbiddenTypes.contains(type) { return false }
        var isNamed = false
        for simple in subject.simples {
            switch simple {
            case .name: isNamed = true
            case .attribute(let name, let op, let value):
                isNamed = true
                if name == "contenteditable" || name == "role" && couldBeMain(op, value) { return false }
            case .pseudo(let name, _):
                if opaque.contains(name) { return false }
            }
        }
        if subject.type == nil, !isNamed { return false }

        // 2. Nor a wrapper around one, `[data-x]:has(main)`, nor one behind a double negation.
        if namesContainer(subject.simples, positive: true) { return false }

        // 3. Nothing that is by construction a direct child of a page-level container, or that hangs from one
        // through elements that say nothing (`main > div > div`), or a sibling of either. The subject's own
        // conditions do not help: `main > div:has(a[href="/x"])` is still a whole region of the page, and
        // `:has` is true for a region as soon as one thing inside it matches. A rule that means the thing
        // inside can name it (`main a[href="/x"]`), or use `match` and `up`, which look before hiding.
        for i in stride(from: selector.count - 1, to: 0, by: -1) {
            let previous = selector[i - 1].compound, combinator = selector[i].combinator
            if combinator == " " { break }
            if couldBeContainer(previous) { return false }
            if combinator == ">", isSpecific(previous) { break }
        }

        // 4. In a style rule, a bare building block is as good as the page: `div`, `main section`,
        // `div:has(article)`. It needs an id, a class or an attribute of its own.
        if use == .css, subject.type.map({ generic.contains($0) || $0.contains("-") }) ?? true, !isSpecific(subject) { return false }
        return true
    }

    private static func couldBeMain(_ op: String?, _ value: String) -> Bool {
        let value = value.lowercased(), main = "main"
        return switch op {
        case nil: true
        case "^=": main.hasPrefix(value) || value.hasPrefix(main)
        case "$=": main.hasSuffix(value) || value.hasSuffix(main)
        case "*=": main.contains(value) || value.contains(main)
        default: value.split(separator: " ").contains { $0 == main }
        }
    }

    private static func couldBeContainer(_ c: Compound) -> Bool {
        if let type = c.type, containers.contains(type) || type == "*" { return true }
        for case .attribute("role", let op, let value) in c.simples where couldBeMain(op, value) { return true }
        for case .pseudo(let name, _) in c.simples where opaque.contains(name) { return true }
        return c.type == nil && !isSpecific(c) || namesContainer(c.simples, positive: true)
    }

    /// Asks for an id, a class, or an attribute that not just any element has.
    private static func isSpecific(_ c: Compound) -> Bool {
        c.simples.contains {
            switch $0 {
            case .name: true
            case .attribute(let name, let op, _): op != nil || name.hasPrefix("data-") || name.hasPrefix("aria-")
            case .pseudo: false
            }
        }
    }

    /// Whether the arguments of these pseudo-classes ask for a page-level container. `:not` turns the question around.
    private static func namesContainer(_ simples: [Simple], positive: Bool) -> Bool {
        for case .pseudo(let name, let arguments) in simples {
            let positive = name == "not" ? !positive : positive
            for c in arguments.lazy.flatMap({ $0 }).map(\.compound) {
                if positive {
                    if let type = c.type, containers.contains(type) { return true }
                    for case .attribute("role", let op?, let value) in c.simples where couldBeMain(op, value) { return true }
                }
                if namesContainer(c.simples, positive: positive) { return true }
            }
        }
        return false
    }

    // MARK: Parser

    private struct Parser {
        private let text: [Unicode.Scalar]
        private var i = 0

        init(_ text: String) { self.text = Array(text.unicodeScalars) }

        var atEnd: Bool { i == text.count }
        private var next: Unicode.Scalar? { i < text.count ? text[i] : nil }

        private mutating func take(_ c: Unicode.Scalar) -> Bool {
            guard next == c else { return false }
            i += 1
            return true
        }
        private mutating func spaces() -> Bool {
            let start = i
            while take(" ") {}
            return i > start
        }
        private mutating func word(orStar: Bool = false) -> String? {
            if orStar, take("*") { return "*" }
            let start = i
            while let c = next, c.isASCII, isWord(UInt8(c.value)) || c == "-" { i += 1 }
            guard i > start else { return nil }
            var s = String.UnicodeScalarView()
            s.append(contentsOf: text[start..<i])
            return String(s)
        }
        private mutating func identifier(orStar: Bool = false) -> String? {
            guard let s = word(orStar: orStar), let first = s.utf8.first, !isDigit(first), s != "-" else { return nil }
            return s
        }

        /// Up to the end or a closing parenthesis.
        mutating func list(relative: Bool) -> [Complex]? {
            var out: [Complex] = []
            repeat {
                guard let selector = complex(relative: relative) else { return nil }
                out.append(selector)
            } while take(",")
            return out
        }

        private mutating func complex(relative: Bool) -> Complex? {
            var out: Complex = []
            _ = spaces()
            var combinator = combinatorHere()
            if combinator != nil, !relative { return nil }
            while true {
                _ = spaces()
                guard let c = compound() else { return nil }
                out.append((combinator, c))
                let gap = spaces()
                if next == nil || next == "," || next == ")" { return out }
                combinator = combinatorHere() ?? (gap ? " " : nil)
                if combinator == nil { return nil }
            }
        }
        private mutating func combinatorHere() -> Character? {
            for c in [">", "+", "~"] as [Unicode.Scalar] where take(c) { return Character(c) }
            return nil
        }

        private mutating func compound() -> Compound? {
            var out = Compound()
            if let c = next, c == "*" || !"#.[:".unicodeScalars.contains(c) {
                guard let type = identifier(orStar: true) else { return nil }
                out.type = type.lowercased()
            }
            while true {
                if take("#") || take(".") {
                    guard identifier() != nil else { return nil }
                    out.simples.append(.name)
                } else if take("[") {
                    guard let attribute = attribute() else { return nil }
                    out.simples.append(attribute)
                } else if take(":") {
                    guard let pseudo = pseudo() else { return nil }
                    out.simples.append(pseudo)
                } else { break }
            }
            return out.type == nil && out.simples.isEmpty ? nil : out
        }

        private mutating func attribute() -> Simple? {
            _ = spaces()
            // The engine's own marks are not for rules.
            guard let name = identifier()?.lowercased(), !name.hasPrefix("data-nel") else { return nil }
            _ = spaces()
            if take("]") { return .attribute(name: name, op: nil, value: "") }
            var op = ""
            for c in ["~", "|", "^", "$", "*"] as [Unicode.Scalar] where take(c) { op.unicodeScalars.append(c); break }
            guard take("=") else { return nil }
            _ = spaces()
            var value = ""
            if let quote = next, quote == "\"" || quote == "'" {
                i += 1
                while let c = next, c != quote { value.unicodeScalars.append(c); i += 1 }
                guard take(quote) else { return nil }
            } else {
                guard let word = identifier() else { return nil }
                value = word
            }
            _ = spaces()
            for c in ["i", "I", "s", "S"] as [Unicode.Scalar] where take(c) { break }
            _ = spaces()
            return take("]") ? .attribute(name: name, op: op + "=", value: value) : nil
        }

        private mutating func pseudo() -> Simple? {
            guard let name = identifier()?.lowercased() else { return nil }
            guard take("(") else { return .pseudo(name, []) }
            var arguments: [Complex] = []
            switch name {
            case "is", "where", "not", "has":
                guard let list = list(relative: name == "has") else { return nil }
                arguments = list
            case "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type", "lang", "dir":
                // "2n + 1", "odd", "es". Not "1 of main".
                _ = spaces()
                var words = 0
                while let c = next, c != ")" {
                    if c == "+" || c == " " { i += 1 } else if word() != nil { words += 1 } else { return nil }
                }
                guard words == 1 || words == 2 && text[..<i].reversed().prefix(while: { $0 != "(" }).contains("+") else { return nil }
            default: return nil
            }
            return take(")") ? .pseudo(name, arguments) : nil
        }
    }
}

// MARK: - Route patterns

/// Route patterns run on the main thread against addresses a page can choose, in two regex engines that both
/// backtrack. This reads the subset of their shared syntax for which the work can be bounded:
///
/// - `^/` first, then literals, `.`, classes, `\d \w \s` and their opposites, escaped punctuation, `$`, groups,
///   alternation inside groups, and lookahead. No other escapes, so no backreferences; no lookbehind, atomic
///   groups, flags or possessive quantifiers.
/// - Only single characters repeat. A group may be optional, and no more.
/// - An unbounded repetition that another one follows must end at a literal it cannot match itself, as in
///   `[^/]+/`. Then it can stop in one place only, and the repetitions do not multiply.
/// - The remaining choices (alternatives, `?`, `{n,m}`) multiply to at most `maxWays`.
///
/// The work is then at most `maxWays` times the length of the path, give or take the pattern's own length.
private struct RoutePattern {
    private static let maxWays = 1024
    private static let maxRepeat = 100

    private enum Node {
        case one(matches: (UInt8) -> Bool, literal: UInt8?)
        case group([[Item]])
        case lookahead([[Item]])
        case end
    }
    private struct Item {
        let node: Node
        var min = 1
        var max: Int? = 1
    }

    static func isCheap(_ pattern: String) -> Bool {
        guard pattern.hasPrefix("^/"), pattern.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return false }
        var parser = Parser(text: Array(pattern.utf8.dropFirst()))
        // One branch: "^/a|b" would not be anchored.
        guard let branches = parser.branches(), parser.atEnd, branches.count == 1 else { return false }
        var loops = count(branches)
        return ways(branches) <= maxWays && stops(branches[0], then: nil, &loops)
    }

    /// Unbounded repetitions.
    private static func count(_ branches: [[Item]]) -> Int {
        branches.joined().reduce(0) { n, item in
            switch item.node {
            case .one: n + (item.max == nil ? 1 : 0)
            case .group(let b), .lookahead(let b): n + count(b)
            case .end: n
            }
        }
    }

    /// How many ways there are through the choices, up to just over the limit.
    private static func ways(_ branches: [[Item]]) -> Int {
        var sum = 0
        for branch in branches {
            var product = 1
            for item in branch {
                let own = switch item.node {
                case .one: item.max.map { $0 - item.min + 1 } ?? 1
                case .group(let b), .lookahead(let b): ways(b) + (item.min == 0 ? 1 : 0)
                case .end: 1
                }
                product = Swift.min(product * own, maxWays + 1)
            }
            sum = Swift.min(sum + product, maxWays + 1)
        }
        return sum
    }

    /// Every unbounded repetition but the last one in the pattern stops at a literal it cannot match.
    private static func stops(_ branch: [Item], then follow: Item?, _ left: inout Int) -> Bool {
        for (i, item) in branch.enumerated() {
            let next = i + 1 < branch.count ? branch[i + 1] : follow
            switch item.node {
            case .one(let matches, _):
                guard item.max == nil else { continue }
                left -= 1
                if left == 0 { continue }
                guard let next, next.min > 0, case .one(_, let literal?) = next.node, !matches(literal) else { return false }
            case .group(let branches):
                for b in branches where !stops(b, then: next, &left) { return false }
            case .lookahead(let branches):
                for b in branches where !stops(b, then: nil, &left) { return false }
            case .end: continue
            }
        }
        return true
    }

    private struct Parser {
        let text: [UInt8]
        var i = 0

        var atEnd: Bool { i == text.count }
        private var next: UInt8? { i < text.count ? text[i] : nil }

        private mutating func take(_ s: StaticString) -> Bool {
            let bytes = Array("\(s)".utf8)
            guard text[i...].starts(with: bytes) else { return false }
            i += bytes.count
            return true
        }

        /// Up to the end or a closing parenthesis.
        mutating func branches() -> [[Item]]? {
            var out: [[Item]] = [[]]
            while let c = next, c != UInt8(ascii: ")") {
                if take("|") { out.append([]); continue }
                guard let node = node() else { return nil }
                var item = Item(node: node)
                guard quantify(&item) else { return nil }
                out[out.count - 1].append(item)
            }
            return out
        }

        private mutating func node() -> Node? {
            if take("$") { return .end }
            if take(".") { return .one(matches: { _ in true }, literal: nil) }
            if take("(") {
                let ahead = take("?=") || take("?!")
                if !ahead { _ = take("?:") }
                // Any other "(?" fails below: a branch cannot start with a quantifier.
                guard let b = branches(), take(")") else { return nil }
                return ahead ? .lookahead(b) : .group(b)
            }
            if take("[") { return set() }
            if take("\\") { return escape() }
            guard let c = next, !"^*+?{}[]()|".utf8.contains(c) else { return nil }
            i += 1
            return .one(matches: { $0 == c }, literal: c)
        }

        private mutating func escape() -> Node? {
            guard let c = next else { return nil }
            i += 1
            let isSpace: (UInt8) -> Bool = { $0 == 0x20 || (0x09...0x0D).contains($0) }
            switch c {
            case UInt8(ascii: "d"): return .one(matches: isDigit, literal: nil)
            case UInt8(ascii: "D"): return .one(matches: { !isDigit($0) }, literal: nil)
            case UInt8(ascii: "w"): return .one(matches: isWord, literal: nil)
            case UInt8(ascii: "W"): return .one(matches: { !isWord($0) }, literal: nil)
            case UInt8(ascii: "s"): return .one(matches: isSpace, literal: nil)
            case UInt8(ascii: "S"): return .one(matches: { !isSpace($0) }, literal: nil)
            default: return isWord(c) ? nil : .one(matches: { $0 == c }, literal: c)
            }
        }

        /// After "[". Unescaped brackets, braces and "&" mean more in one of the two engines, so they are refused.
        private mutating func set() -> Node? {
            let negated = take("^")
            var parts: [(UInt8) -> Bool] = [], canRange: UInt8?
            while let c = next, c != UInt8(ascii: "]") {
                if c == UInt8(ascii: "-"), let low = canRange, i + 1 < text.count, text[i + 1] != UInt8(ascii: "]") {
                    i += 1
                    guard case .one(_, let high?)? = member(), low <= high, low != UInt8(ascii: "-"), high != UInt8(ascii: "-") else { return nil }
                    parts.append { (low...high).contains($0) }
                    canRange = nil
                } else {
                    // A "-" that is neither first nor last nor a range.
                    if c == UInt8(ascii: "-"), !parts.isEmpty, i + 1 < text.count, text[i + 1] != UInt8(ascii: "]") { return nil }
                    guard case .one(let matches, let literal)? = member() else { return nil }
                    parts.append(matches)
                    canRange = literal
                }
            }
            guard take("]"), !parts.isEmpty else { return nil }
            let all = parts
            return .one(matches: { c in all.contains { $0(c) } != negated }, literal: nil)
        }
        private mutating func member() -> Node? {
            if take("\\") { return escape() }
            guard let c = next, !"[]{}&^".utf8.contains(c) else { return nil }
            i += 1
            return .one(matches: { $0 == c }, literal: c)
        }

        private mutating func quantify(_ item: inout Item) -> Bool {
            if take("?") {
                item.min = 0
            } else if take("*") {
                (item.min, item.max) = (0, nil)
            } else if take("+") {
                item.max = nil
            } else if take("{") {
                guard let low = number() else { return false }
                item.min = low
                item.max = low
                if take(",") {
                    item.max = nil
                    if next != UInt8(ascii: "}") {
                        guard let high = number(), high >= low else { return false }
                        item.max = high
                    }
                }
                guard take("}") else { return false }
            } else { return true }

            _ = take("?") // lazy
            // A second quantifier, a possessive "+" among them, fails as the start of the next item.
            switch item.node {
            case .one: return true
            case .group: return item.min == 0 && item.max == 1
            case .lookahead, .end: return false
            }
        }
        private mutating func number() -> Int? {
            var n = 0, digits = 0
            while let c = next, isDigit(c), digits < 4 { n = n * 10 + Int(c - 48); i += 1; digits += 1 }
            return digits > 0 && n <= maxRepeat ? n : nil
        }
    }
}
