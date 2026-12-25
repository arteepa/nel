#if os(macOS)
import CryptoKit
import Foundation
import NelCore

/// The commands. Everything they touch besides files is passed in.
///
/// Exit codes: 0 for success, 1 for any failure. `verify` keeps 1 for "not signed by an accepted key", which the
/// publishing workflow expects before the maintainer has signed, and uses 2 when it could not check.
struct Tool {
    var keys: KeyStore
    /// The keys phones accept.
    var publicKeys = FilterSignature.publicKeys
    var now = Date()
    var timeZone = TimeZone.current
    /// A line from standard input.
    var input: () -> String?
    var out: (String) -> Void
    var err: (String) -> Void

    static let usage = """
    usage: nel-filters validate <filters.json>
           nel-filters lint <filters.json> [--base <older filters.json>]
           nel-filters verify <filters.json> <filters.json.sig> [--key <base64 public key>]...
           nel-filters keygen <main|backup>
           nel-filters export-key <main|backup>
           nel-filters import-key <main|backup>    (reads the base64 private key from standard input)
           nel-filters bump <filters.json>
           nel-filters sign <filters.json> [--key-name <main|backup>]
    """

    /// Ends the command with one line on standard error.
    private struct Stop: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
    private struct Usage: Error {}

    func run(arguments: [String]) -> Int32 {
        let command = arguments.first ?? "", rest = Array(arguments.dropFirst())
        do {
            switch command {
            case "validate": return try validate(rest)
            case "lint": return try lint(rest)
            case "verify": return try verify(rest)
            case "keygen": return try keygen(rest)
            case "export-key": return try exportKey(rest)
            case "import-key": return try importKey(rest)
            case "bump": return try bump(rest)
            case "sign": return try sign(rest)
            case "help", "-h", "--help": out(Self.usage); return 0
            default: throw Usage()
            }
        } catch {
            err(error is Usage ? Self.usage : "error: \(error)")
            return command == "verify" ? 2 : 1
        }
    }

    // MARK: Checks

    private func validate(_ arguments: [String]) throws -> Int32 {
        let (files, _) = try parse(arguments, files: 1)
        guard let file = validated(try read(files[0])) else { return 1 }
        report(file)
        return 0
    }

    private func lint(_ arguments: [String]) throws -> Int32 {
        let (files, options) = try parse(arguments, files: 1, options: ["--base"])
        guard (options["--base"] ?? []).count <= 1 else { throw Usage() }
        let data = try read(files[0]), base = try options["--base"]?.first.map(read)

        var failed = false
        let file = validated(data)
        if let file {
            for problem in Lint.problems(file) { err("error: \(problem)"); failed = true }
            for remark in Lint.remarks(file) { err("warning: \(remark)") }
        } else { failed = true }
        // Reported even when the file itself is wrong.
        if let base, let problem = Lint.versionProblem(data, base: base) { err("base: \(problem)"); failed = true }

        if failed { return 1 }
        if let file { report(file) }
        return 0
    }

    private func verify(_ arguments: [String]) throws -> Int32 {
        let (files, options) = try parse(arguments, files: 2, options: ["--key"])
        let accepted = options["--key"] ?? publicKeys
        let data = try read(files[0]), signature = try read(files[1])
        guard !accepted.isEmpty else {
            err("error: no public keys: FilterSignature.publicKeys is empty")
            return 1
        }
        guard FilterSignature.verify(data, signature: signature, keys: accepted) else {
            err("error: the signature does not match the file and any accepted key")
            return 1
        }
        out("ok: signature verified")
        return 0
    }

    private func validated(_ data: Data) -> FilterFile? {
        do { return try FilterValidator.validate(data) } catch { err("error: \(error)"); return nil }
    }

    private func report(_ file: FilterFile) {
        let set = FilterSet(file: file)
        for site in Site.allCases {
            let runs = Set(set.rules(for: site).map(\.id))
            for rule in file.sites[site.rawValue]?.rules ?? [] where !runs.contains(rule.id) {
                err("warning: \(rule.id): skipped by engine level \(Engine.level)")
            }
        }
        let sites = file.sites.values
        out("ok: version \(file.version), \(sites.reduce(0) { $0 + $1.rules.count }) rules, \(sites.reduce(0) { $0 + $1.routes.count }) routes")
    }

    // MARK: Keys

    private func keyName(_ arguments: [String]) throws -> String {
        let (names, _) = try parse(arguments, files: 1)
        return try checkedKeyName(names[0])
    }
    private func checkedKeyName(_ name: String) throws -> String {
        guard ["main", "backup"].contains(name) else { throw Stop("the key name is main or backup, not \(name)") }
        return name
    }

    private func keygen(_ arguments: [String]) throws -> Int32 {
        let name = try keyName(arguments), key = Curve25519.Signing.PrivateKey()
        try keys.add(key.rawRepresentation, name: name)
        showPublicKey(of: key)
        return 0
    }

    private func exportKey(_ arguments: [String]) throws -> Int32 {
        let key = try keys.read(try keyName(arguments))
        err("warning: this is the private key. Keep it in a password manager and nowhere else.")
        out(key.base64EncodedString())
        return 0
    }

    private func importKey(_ arguments: [String]) throws -> Int32 {
        let name = try keyName(arguments)
        guard let text = input()?.trimmingCharacters(in: .whitespacesAndNewlines), let raw = Data(base64Encoded: text),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw Stop("standard input is not a base64 private key")
        }
        try keys.add(key.rawRepresentation, name: name)
        showPublicKey(of: key)
        return 0
    }

    private func showPublicKey(of key: Curve25519.Signing.PrivateKey) {
        out(key.publicKey.rawRepresentation.base64EncodedString())
        out("Public key. Add it to FilterSignature.publicKeys in Packages/NelCore/Sources/NelCore/FilterSignature.swift.")
    }

    // MARK: Publishing

    private func bump(_ arguments: [String]) throws -> Int32 {
        let (files, _) = try parse(arguments, files: 1)
        var data = try read(files[0])
        guard let range = JSONText.topLevelInteger("version", in: data),
              let current = Int(String(decoding: data[range], as: UTF8.self)) else {
            throw Stop("\(files[0]): no version number to raise")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: now)
        let first = ((day.year! * 100 + day.month!) * 100 + day.day!) * 100 + 1
        guard current < Int.max else { throw Stop("version \(current) cannot be raised") }
        let version = max(first, current + 1)
        data.replaceSubrange(range, with: Data(String(version).utf8))
        try write(data, to: files[0])
        out(String(version))
        return 0
    }

    private func sign(_ arguments: [String]) throws -> Int32 {
        let (files, options) = try parse(arguments, files: 1, options: ["--key-name"])
        guard (options["--key-name"] ?? []).count <= 1 else { throw Usage() }
        let name = try checkedKeyName(options["--key-name"]?.first ?? "main")
        let data = try read(files[0])
        guard validated(data) != nil else { return 1 }

        let raw = try keys.read(name)
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw Stop("the \(name) key in the Keychain is not a signing key")
        }
        let path = files[0] + ".sig", publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        try write(Data((try key.signature(for: data).base64EncodedString() + "\n").utf8), to: path)
        guard FilterSignature.verify(try read(files[0]), signature: try read(path), keys: [publicKey]) else {
            throw Stop("\(path) does not verify; did the file change while signing?")
        }
        if !publicKeys.isEmpty, !publicKeys.contains(publicKey) {
            err("warning: the \(name) key is not in FilterSignature.publicKeys, so phones will not accept this file")
        }
        out("ok: wrote \(path)")
        return 0
    }

    // MARK: Arguments and files

    private func parse(_ arguments: [String], files count: Int, options known: Set<String> = []) throws -> ([String], [String: [String]]) {
        var files: [String] = [], options: [String: [String]] = [:], i = 0
        while i < arguments.count {
            let a = arguments[i]
            if known.contains(a) {
                guard i + 1 < arguments.count else { throw Usage() }
                options[a, default: []].append(arguments[i + 1])
                i += 2
            } else {
                guard !a.hasPrefix("--") else { throw Usage() }
                files.append(a)
                i += 1
            }
        }
        guard files.count == count else { throw Usage() }
        return (files, options)
    }

    private func read(_ path: String) throws -> Data {
        do { return try Data(contentsOf: URL(filePath: path)) } catch { throw Stop("cannot read \(path)") }
    }
    private func write(_ data: Data, to path: String) throws {
        do { try data.write(to: URL(filePath: path), options: .atomic) } catch { throw Stop("cannot write \(path)") }
    }
}

/// Finds a value in JSON text, so that it can be changed without touching any other byte.
enum JSONText {
    /// Where the integer for `key` is in the outermost object. Nil when there is none, or more than one.
    static func topLevelInteger(_ key: String, in data: Data) -> Range<Data.Index>? {
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { return nil }
        // The text is valid JSON from here on.
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
        var found: [Range<Data.Index>] = [], depth = 0, i = data.startIndex, isKey = false
        while i < data.endIndex {
            switch data[i] {
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1; isKey = true
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            case UInt8(ascii: ","): isKey = true
            case UInt8(ascii: ":"): isKey = false
            case quote:
                let start = i + 1
                i = start
                while data[i] != quote { i += data[i] == backslash ? 2 : 1 }
                guard depth == 1, isKey, data[start..<i].elementsEqual(key.utf8) else { break }
                var end = data[i...].firstIndex(of: UInt8(ascii: ":"))! + 1
                while [0x20, 0x09, 0x0A, 0x0D].contains(data[end]) { end += 1 }
                let first = end
                while (48...57).contains(data[end]) { end += 1 }
                // "1.5", "1e3", "-1" and "\"1\"" are not versions.
                guard end > first, ![UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E")].contains(data[end]) else { return nil }
                found.append(first..<end)
            default: break
            }
            i += 1
        }
        return found.count == 1 ? found[0] : nil
    }
}
#endif
