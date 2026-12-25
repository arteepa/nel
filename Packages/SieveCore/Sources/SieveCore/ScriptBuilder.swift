import Foundation

public enum ScriptBuilder {
    public static let worldName = "sieve"
    public static let handlerName = "sieve"

    /// Engine, site pack and boot call, wrapped so that nothing runs (and `window.__sieve` stays
    /// undefined) on hosts the site does not own, such as a Facebook login page.
    public static func userScriptSource(config: BridgeConfig) throws -> String {
        guard let site = Site(rawValue: config.site) else { throw CocoaError(.coderInvalidValue) }
        return """
        (function () {
        if (!\(try json(site.appHosts.sorted())).includes(location.hostname)) return;
        \(try resource("engine"))
        \(try resource(site.rawValue))
        __sieve.boot(\(try json(config)));
        })();
        """
    }

    public static func updateCall(config: BridgeConfig) -> String {
        // Strings, integers and booleans only, so encoding cannot fail.
        "window.__sieve&&__sieve.update(\(try! json(config)));"
    }

    public static func pauseCall(_ paused: Bool) -> String {
        "window.__sieve&&__sieve.setPaused(\(paused));"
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
