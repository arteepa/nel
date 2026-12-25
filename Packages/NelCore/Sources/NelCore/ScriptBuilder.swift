import Foundation

public enum ScriptBuilder {
    public static let worldName = "nel"
    public static let handlerName = "nel"

    /// Engine, the site's rules and boot call, wrapped so that nothing runs (and `window.__nel` stays
    /// undefined) on hosts the site does not own, such as a Facebook login page.
    /// Pass the `FilterSet` that `config` was made from. Rules this engine cannot run are not in it, and what
    /// is emitted is encoded here from typed values: a file's own bytes never reach the script.
    public static func userScriptSource(config: BridgeConfig, filters: FilterSet = .bundled) throws -> String {
        guard let site = Site(rawValue: config.site) else { throw CocoaError(.coderInvalidValue) }
        return """
        (function () {
        if (!\(try json(site.appHosts.sorted())).includes(location.hostname)) return;
        \(try resource("engine"))
        __nel.register(\(try json(site.rawValue)), \(try json(filters.rules(for: site).map(\.forPage))));
        __nel.boot(\(try json(config)));
        })();
        """
    }

    public static func updateCall(config: BridgeConfig) -> String {
        // Strings, integers and booleans only, so encoding cannot fail.
        "window.__nel&&__nel.update(\(try! json(config)));"
    }

    public static func pauseCall(_ paused: Bool) -> String {
        "window.__nel&&__nel.setPaused(\(paused));"
    }

    private static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func resource(_ name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
