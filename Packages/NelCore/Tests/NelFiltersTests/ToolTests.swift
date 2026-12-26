#if os(macOS)
import CryptoKit
import XCTest
import NelCore
@testable import nel_filters

/// Never the real Keychain.
private final class MemoryKeyStore: KeyStore {
    var keys: [String: Data] = [:]
    func add(_ key: Data, name: String) throws {
        guard keys[name] == nil else { throw KeyStoreError.exists(name) }
        keys[name] = key
    }
    func read(_ name: String) throws -> Data {
        guard let key = keys[name] else { throw KeyStoreError.missing(name) }
        return key
    }
}

final class ToolTests: XCTestCase {
    private var folder: URL!
    private var store = MemoryKeyStore()
    private var publicKeys: [String] = []
    private var input: String?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "nel-filters-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ arguments: String...) -> (code: Int32, out: [String], err: [String]) {
        var out: [String] = [], err: [String] = []
        let noon = ISO8601DateFormatter().date(from: "2026-12-25T12:00:00Z")!
        let tool = Tool(keys: store, publicKeys: publicKeys, now: noon, timeZone: .gmt, input: { self.input }, out: { out.append($0) }, err: { err.append($0) })
        return (tool.run(arguments: arguments), out, err)
    }

    private func write(_ text: String, _ name: String = "filters.json") throws -> String {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url.path()
    }
    private func file(version: Int = 2026122501, rule: String = #""css": [".promo"], "note": "Seen""#, detail: String = #""en": "D", "es": "D""#) -> String {
        #"""
        { "format": 1, "version": \#(version), "sites": {
          "instagram": { "filters": [], "routes": [], "rules": [] },
          "tiktok": { "filters": [], "routes": [], "rules": [] },
          "x": { "filters": [{ "id": "t.f", "default": true, "title": { "en": "T", "es": "T" }, "detail": { \#(detail) } }],
                 "routes": [{ "pattern": "^/a", "cls": "post" }], "rules": [{ "id": "t.r", "filter": "t.f", "on": "*", \#(rule) }] } } }

        """#
    }

    func testValidate() throws {
        var r = run("validate", try write(file()))
        XCTAssertEqual(r.code, 0); XCTAssertEqual(r.out, ["ok: version 2026122501, 1 rules, 1 routes"]); XCTAssertEqual(r.err, [])
        r = run("validate", try write(file(rule: #""css": ["body"]"#)))
        XCTAssertEqual(r.code, 1); XCTAssertEqual(r.out, []); XCTAssertEqual(r.err, ["error: t.r: selector could hide a page-level container: body"])
        r = run("validate", try write(file(rule: #""later": 1"#)))
        XCTAssertEqual(r.code, 0); XCTAssertEqual(r.err, ["warning: t.r: skipped by engine level 1"])
        XCTAssertEqual(run("validate", folder.path() + "none").code, 1)
    }

    func testUsage() throws {
        let f = try write(file())
        for arguments in [[], ["nope"], ["validate"], ["validate", f, f], ["validate", f, "--key", "a"], ["lint", f, "--base"], ["keygen"], ["sign", f, "--key-name"]] {
            var err: [String] = []
            let tool = Tool(keys: store, input: { nil }, out: { _ in XCTFail() }, err: { err.append($0) })
            XCTAssertEqual(tool.run(arguments: arguments), 1)
            XCTAssertEqual(err, [Tool.usage])
        }
        XCTAssertEqual(run("verify", f).code, 2)
        XCTAssertEqual(run("help").code, 0)
    }

    func testLint() throws {
        XCTAssertEqual(run("lint", try write(file())).code, 0)
        var r = run("lint", try write(file(rule: #""css": [".x1ab2c", ".promo"]"#, detail: #""en": "D""#)))
        XCTAssertEqual(r.code, 1); XCTAssertEqual(r.out, [])
        XCTAssertEqual(r.err, ["error: t.f: detail has no \"es\"",
                               "error: t.r: .x1ab2c looks like a generated class name, which changes with every build of the site",
                               "warning: t.r: no note saying whether it was seen live or is a guess"])
        r = run("lint", try write(file(rule: #""css": [".promo"]"#)))
        XCTAssertEqual(r.code, 0); XCTAssertEqual(r.err.count, 1)
        r = run("lint", try write(#"{ "format": 1, "version": 1, "sites": {} }"#))
        XCTAssertEqual(r.code, 1); XCTAssertEqual(r.err, ["error: site \"instagram\" is missing", "error: site \"x\" is missing", "error: site \"tiktok\" is missing"])
    }

    func testLintAgainstAnOlderFile() throws {
        let base = try write(file(), "base.json"), changed = #""css": [".other"], "note": "Seen""#
        XCTAssertEqual(run("lint", try write(file()), "--base", base).code, 0, "unchanged")
        XCTAssertEqual(run("lint", "--base", base, try write(file(version: 2026122502, rule: changed))).code, 0, "changed and raised")
        for version in [2026122501, 2026122401] {
            let r = run("lint", try write(file(version: version, rule: changed)), "--base", base)
            XCTAssertEqual(r.code, 1); XCTAssertEqual(r.err.count, 1); XCTAssertTrue(r.err[0].hasPrefix("base: "), r.err[0])
        }
        // White space counts: the signature is over the bytes.
        XCTAssertEqual(run("lint", try write(file() + "\n"), "--base", base).code, 1)
        let both = run("lint", try write(file(rule: #""css": ["body"]"#)), "--base", base)
        XCTAssertEqual(both.err.map { $0.prefix(5) }, ["error", "base:"])
        // An older file this version would refuse still has a version to compare with.
        XCTAssertEqual(run("lint", try write(file()), "--base", try write(#"{ "version": 1, "old": true }"#, "base.json")).code, 0)
        XCTAssertEqual(run("lint", try write(file()), "--base", folder.path() + "none").code, 1)
    }

    func testGeneratedClassNames() {
        for s in [".x1ab2c", "._a9zs", ".x1lliihq", ".css-175oi2r", ".r-1loqt21", "div.a > ._ab8w:not(.b)", ".a:not(.x78zum5)", #"[class*="x1ab2c"]"#, #"[class="a _a9zs"]"#, ".k3j9f2"] {
            XCTAssertEqual(Lint.generatedClasses(in: s).count, 1, s)
        }
        for s in [".promo", ".x", ".x1", ".col2", ".h1", ".section-2", ".item3", ".web3site", ".mp4", ".top10", "._private", ".r-title", ".css-grid", ".xlarge",
                  "a[href=\"/.x1ab2c\"]", "[data-testid=\"UserCell\"]", "article:has(a[href^=\"/i/connect_people\"])",
                  // TikTok: matches the readable part of a class name.
                  "[class*=\"DivTabContainer\"]", "[class*=\"DivGuessSearchTitle\"] ~ div [class*=\"DivSearchSuggestWrapper\"]"] {
            XCTAssertEqual(Lint.generatedClasses(in: s), [], s)
        }
        for rule in Site.allCases.flatMap(FilterSet.bundled.rules(for:)) {
            for s in (rule.css ?? []) + [rule.match, rule.up, rule.unless].compactMap({ $0 }) { XCTAssertEqual(Lint.generatedClasses(in: s), [], s) }
        }
    }

    func testBumpChangesOnlyTheNumber() throws {
        for (old, new) in [(1, 2026122501), (2026122501, 2026122502), (2026122407, 2026122501), (2026122599, 2026122600), (2027010101, 2027010102)] {
            // Odd formatting, an escaped quote, a "version" in other places, and a key this version cannot write back.
            let text = { (v: Int) in "{\r\n\t\"note \\\"version\\\": 7\": {\"version\": 5},\"sites\": [\"version\", {\"version\":6}, \"é\"] ,\n \"version\"  :\t\(v) ,\"later\":[1.50]}\n\n" }
            let path = try write(text(old)), r = run("bump", path)
            XCTAssertEqual(r.code, 0); XCTAssertEqual(r.out, [String(new)])
            XCTAssertEqual(try Data(contentsOf: URL(filePath: path)), Data(text(new).utf8))
        }
        for bad in ["", "[]", "{}", #"{ "version": "1" }"#, #"{ "version": 1.5 }"#, #"{ "version": -1 }"#, #"{ "a": { "version": 1 } }"#, #"{ "version": 1 "#] {
            let path = try write(bad)
            XCTAssertEqual(run("bump", path).code, 1, bad)
            XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), bad)
        }
        XCTAssertEqual(run("bump", folder.path() + "none").code, 1)
    }

    func testKeys() throws {
        let made = run("keygen", "main")
        XCTAssertEqual(made.code, 0); XCTAssertEqual(made.out.count, 2); XCTAssertTrue(made.out[1].contains("FilterSignature.publicKeys"))
        let raw = try XCTUnwrap(store.keys["main"]), key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        XCTAssertEqual(made.out[0], key.publicKey.rawRepresentation.base64EncodedString())
        XCTAssertFalse(made.out.joined().contains(raw.base64EncodedString()))
        XCTAssertEqual(run("keygen", "main").code, 1)
        XCTAssertEqual(store.keys["main"], raw, "never replaced")
        XCTAssertEqual(run("keygen", "other").code, 1)

        let exported = run("export-key", "main")
        XCTAssertEqual(exported.code, 0); XCTAssertEqual(exported.out, [raw.base64EncodedString()]); XCTAssertEqual(exported.err.count, 1)
        XCTAssertEqual(run("export-key", "backup").code, 1)

        input = exported.out[0]
        XCTAssertEqual(run("import-key", "main").code, 1, "never replaced")
        store = MemoryKeyStore()
        XCTAssertEqual(run("import-key", "main").out.first, made.out[0])
        XCTAssertEqual(store.keys["main"], raw)
        for bad in [nil, "", "junk", "AAAA"] { input = bad; XCTAssertEqual(run("import-key", "backup").code, 1) }
        XCTAssertNil(store.keys["backup"])
    }

    func testSignAndVerify() throws {
        let path = try write(file()), signature = path + ".sig"
        XCTAssertEqual(run("sign", path).code, 1, "no key yet")
        let main = run("keygen", "main").out[0], backup = run("keygen", "backup").out[0]
        XCTAssertEqual(run("verify", path, signature, "--key", main).code, 2, "no signature yet")

        var r = run("sign", path)
        XCTAssertEqual(r.code, 0); XCTAssertEqual(r.err, []); XCTAssertEqual(r.out, ["ok: wrote \(signature)"])
        let text = try String(contentsOfFile: signature, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("=\n")); XCTAssertEqual(Data(base64Encoded: String(text.dropLast()))?.count, 64)

        XCTAssertEqual(run("verify", path, signature, "--key", main).code, 0)
        XCTAssertEqual(run("verify", path, signature, "--key", backup, "--key", main).code, 0)
        XCTAssertEqual(run("verify", path, signature, "--key", backup).code, 1)
        r = run("verify", path, signature)
        XCTAssertEqual(r.code, 1); XCTAssertEqual(r.err, ["error: no public keys: FilterSignature.publicKeys is empty"])

        publicKeys = [backup]
        r = run("sign", path)
        XCTAssertEqual(r.code, 0); XCTAssertEqual(r.err.count, 1); XCTAssertTrue(r.err[0].hasPrefix("warning:"))
        XCTAssertEqual(run("verify", path, signature).code, 1)
        XCTAssertEqual(run("sign", path, "--key-name", "backup").err, [])
        XCTAssertEqual(run("verify", path, signature).code, 0)

        _ = try write(file() + " ")
        XCTAssertEqual(run("verify", path, signature).code, 1, "changed after signing")
    }

    func testAnInvalidFileIsNotSigned() throws {
        _ = run("keygen", "main")
        let path = try write(file(rule: #""css": ["body"]"#))
        XCTAssertEqual(run("sign", path).code, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".sig"))
    }
}
#endif
