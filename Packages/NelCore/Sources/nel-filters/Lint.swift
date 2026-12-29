#if os(macOS)
import Foundation
import NelCore

/// What this repository asks of its own file, beyond what the app enforces.
enum Lint {
    static let languages = ["en", "es"]

    static func problems(_ file: FilterFile) -> [String] {
        var out: [String] = []
        for site in Site.allCases {
            guard let contents = file.sites[site.rawValue] else { out.append("site \"\(site.rawValue)\" is missing"); continue }
            for entry in contents.filters {
                for (key, texts) in [("title", entry.title), ("detail", entry.detail)] {
                    for language in languages where texts[language] == nil { out.append("\(entry.id): \(key) has no \"\(language)\"") }
                }
            }
            for rule in contents.rules {
                let selectors = (rule.css ?? []) + (rule.curtain ?? []) + [rule.match, rule.up, rule.unless].compactMap { $0 }
                for name in selectors.flatMap(generatedClasses) {
                    out.append("\(rule.id): \(name) looks like a generated class name, which changes with every build of the site")
                }
            }
        }
        return out
    }

    static func remarks(_ file: FilterFile) -> [String] {
        Site.allCases.flatMap { file.sites[$0.rawValue]?.rules ?? [] }
            .filter { ($0.note ?? "").isEmpty }
            .map { "\($0.id): no note saying whether it was seen live or is a guess" }
    }

    /// Nil if the two are the same file, or the new one has a higher version.
    static func versionProblem(_ data: Data, base: Data) -> String? {
        if data == base { return nil }
        // Only the version: the older file may predate a limit.
        struct Header: Decodable { let version: Int }
        guard let old = try? JSONDecoder().decode(Header.self, from: base).version else { return "the older file has no version" }
        guard let new = try? JSONDecoder().decode(Header.self, from: data).version else { return "the file has no version" }
        return new > old ? nil : "the file changed, but its version \(new) is not higher than \(old); run nel-filters bump"
    }

    /// Class names such as ".x1ab2c", "._a9zs" and ".css-175oi2r", in class selectors and `[class…="…"]`.
    /// Looks for the forms Instagram and X use (TikTok puts a readable name after its hash, which rules match with `[class*=…]`), and lets anything that reads as a word with a number through.
    static func generatedClasses(in selector: String) -> [String] {
        let inAttributes = selector.matches(of: #/\[\s*class\s*[~|^$*]?=\s*["']?([^"'\]]*)/#).flatMap { $0.1.split(separator: " ") }
        let bare = selector.replacing(#/"[^"]*"|'[^']*'/#, with: "").matches(of: #/\.([A-Za-z_-][\w-]*)/#).map(\.1)
        return (bare + inAttributes).filter(looksGenerated).map { "." + $0 }
    }

    private static func looksGenerated(_ name: Substring) -> Bool {
        // "x1ab2c", "x78zum5": atomic CSS, always lowercase.
        if name.wholeMatch(of: #/x\d[a-z0-9]{3,7}/#) != nil { return name.dropFirst().contains(where: \.isLetter) }
        // "_a9zs", "css-175oi2r", "r-1loqt21": a short hash with a digit before a letter.
        if let hash = name.wholeMatch(of: #/(?:_|css-|r-)([A-Za-z0-9]{4,8})/#)?.1 { return hash.contains(#/\d[A-Za-z]/#) }
        // "k3j9f2": letters and digits taking turns.
        return name.wholeMatch(of: #/[A-Za-z0-9]{5,10}/#) != nil && name.matches(of: #/\d+/#).count >= 3
    }
}
#endif
