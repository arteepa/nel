import CryptoKit
import Network
import XCTest
@testable import NelCore

/// Nothing here contacts GitHub: answers come from a stub, a `URLProtocol` or a server on this Mac.
@MainActor
final class FilterUpdateTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private var suite = ""
    private var defaults: UserDefaults!
    private var directory: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }

    override func setUp() async throws {
        suite = "nel.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        directory = FileManager.default.temporaryDirectory.appending(path: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Store: install

    func testInstallAndRelaunch() throws {
        let store = makeStore()
        XCTAssertEqual(store.active().version, 10)
        XCTAssertEqual(try install(11, store).version, 11)
        XCTAssertEqual(store.active().version, 11)
        XCTAssertEqual(store.lastUpdated, clock)
        try install(12, store)
        XCTAssertEqual(try files(), ["current.json", "current.sig", "previous.json", "previous.sig"], "no temporary files stay")
        XCTAssertEqual(makeStore().active().version, 12)
        XCTAssertEqual(makeStore(bundled: 12).active().version, 12)
        XCTAssertEqual(makeStore(bundled: 13).active().version, 13, "a newer build wins")
    }

    func testRefusedFilesChangeNothing() throws {
        let store = makeStore()
        try install(11, store)
        try install(12, store)
        let before = try contents()

        let good = file(13)
        var changed = good
        changed[changed.firstIndex(of: UInt8(ascii: "3"))!] = UInt8(ascii: "4")
        let other = try Curve25519.Signing.PrivateKey().signature(for: good).base64EncodedData()
        let broken = Data(#"{"format":1,"version":13}"#.utf8), later = Data(#"{"format":2}"#.utf8)
        let large = good + Data(repeating: UInt8(ascii: " "), count: FilterStore.maxFileBytes)

        assertThrows(.badSignature) { try store.install(data: good, signature: other) }
        assertThrows(.badSignature) { try store.install(data: changed, signature: self.sign(good)) }
        assertThrows(.badSignature) { try store.install(data: good, signature: Data()) }
        assertThrows(.notNewer(12)) { try self.install(12, store) }
        assertThrows(.notNewer(11)) { try self.install(11, store) }
        for data in [broken, later, large] {
            XCTAssertThrowsError(try store.install(data: data, signature: sign(data))) {
                guard case .invalid = $0 as? FilterStore.InstallError else { return XCTFail("\($0)") }
            }
        }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(store.active().version, 12)
    }

    func testFailedWriteChangesNothing() throws {
        let store = makeStore()
        try install(11, store)
        try install(12, store)
        let before = try contents()
        // A folder in the way of the last temporary file.
        let obstacle = directory.appending(path: "current.sig.new")
        try FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true)
        assertThrows(.notSaved) { try self.install(13, store) }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(store.active().version, 12)
        XCTAssertNoThrow(try install(13, store))
    }

    func testInterruptedInstallFallsBackToThePreviousFile() throws {
        try install(11, makeStore())
        try install(12, makeStore())
        try file(13).write(to: directory.appending(path: "current.json")) // Its signature was never replaced.
        XCTAssertEqual(makeStore().active().version, 11)
        XCTAssertEqual(try files(), ["previous.json", "previous.sig"])
        try install(13, makeStore())
        XCTAssertEqual(makeStore().active().version, 13)
    }

    func testFilesAreDroppedWhenTheKeysChange() throws {
        try install(11, makeStore())
        try install(12, makeStore())
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        XCTAssertEqual(makeStore(keys: [other]).active().version, 10)
        XCTAssertEqual(try files(), [])
    }

    func testUseBundledKeepsTheDownload() throws {
        let store = makeStore()
        XCTAssertFalse(store.usesBundled)
        XCTAssertTrue(store.updatesAutomatically)
        try install(11, store)
        store.usesBundled = true
        XCTAssertEqual(store.active().version, 10)
        XCTAssertEqual(makeStore().active().version, 10)
        store.usesBundled = false
        XCTAssertEqual(store.active().version, 11)
    }

    // MARK: - Store: rollback

    func testSecondEmptyPageRollsBackForGood() throws {
        var store = makeStore()
        try install(11, store)
        clock += 48 * 3600
        try install(12, store)
        let page = UUID()
        XCTAssertFalse(store.recordEmptyPage(version: 12, page: page))
        XCTAssertFalse(store.recordEmptyPage(version: 12, page: page), "same page load")
        XCTAssertEqual(store.active().version, 12)
        store = makeStore() // The count survives a relaunch.
        clock += 23 * 3600
        XCTAssertTrue(store.recordEmptyPage(version: 12, page: UUID()))
        XCTAssertEqual(store.active().version, 11)
        assertThrows(.rejected(12)) { try self.install(12, store) }
        assertThrows(.rejected(12)) { try self.install(12, self.makeStore()) }
        for _ in 1...3 { XCTAssertFalse(store.recordEmptyPage(version: 11, page: UUID()), "11 proved itself before") }
        XCTAssertEqual(try install(13, store).version, 13)
        XCTAssertEqual(try files().count, 4, "11 is kept behind it")
    }

    func testRollbackWithoutPreviousGoesToBundled() throws {
        let store = makeStore()
        try install(11, store)
        _ = store.recordEmptyPage(version: 11, page: UUID())
        XCTAssertTrue(store.recordEmptyPage(version: 11, page: UUID()))
        XCTAssertEqual(store.active().version, 10)
        XCTAssertEqual(try files(), [])
    }

    func testEmptyPagesThatDoNotCount() throws {
        let store = makeStore()
        for _ in 1...3 { XCTAssertFalse(store.recordEmptyPage(version: 10, page: UUID()), "bundled") }
        try install(11, store)
        for _ in 1...3 { XCTAssertFalse(store.recordEmptyPage(version: 10, page: UUID()), "a page from before the update") }
        XCTAssertFalse(store.recordEmptyPage(version: 11, page: UUID()))
        clock += 24 * 3600
        XCTAssertFalse(store.recordEmptyPage(version: 11, page: UUID()), "after 24 hours")
        XCTAssertEqual(store.active().version, 11)
    }

    // MARK: - Store: new filters

    func testNewFiltersAreMarkedOnce() throws {
        let store = makeStore()
        XCTAssertEqual(store.newFilters(in: store.active()), [], "first launch")
        try install(11, store, filters: ["ig.old", "ig.fresh"])
        XCTAssertEqual(makeStore().newFilters(in: store.active()), [FilterID(rawValue: "ig.fresh")])
        store.markSeen(store.active())
        XCTAssertEqual(store.newFilters(in: store.active()), [])
        XCTAssertEqual(makeStore().newFilters(in: store.active()), [])
    }

    func testVersionDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        XCTAssertEqual(set(2026122501).date(in: calendar), Date(timeIntervalSince1970: 1_798_156_800))
        for bad in [0, 11, 2026130101, 2026023001] { XCTAssertNil(set(bad).date(in: calendar), "\(bad)") }
    }

    // MARK: - Updater

    func testUpdates() async {
        let store = makeStore(), transport = StubTransport(answers(11))
        let updater = FilterUpdater(store: store, transport: transport)
        await assertCheck(updater, .updated(11))
        XCTAssertEqual(store.active().version, 11)
        XCTAssertEqual(store.lastChecked, clock)
        clock += 24 * 3600
        await assertCheck(updater, .upToDate)
        XCTAssertEqual(transport.requests.count, 4)
        XCTAssertEqual(transport.limits, [256 * 1024, 1024, 256 * 1024, 1024])
    }

    func testBadAnswers() async throws {
        func outcome(_ answer: @escaping (URL) throws -> Data) async -> FilterUpdater.Outcome {
            clock += 60
            return await FilterUpdater(store: makeStore(), transport: StubTransport(answer)).check(force: true)
        }
        let good = answers(11), sig = sign(file(12)), broken = Data("{}".utf8), brokenSig = sign(broken)
        var result = await outcome { $0 == FilterUpdater.fileURL ? try good($0) : sig }
        XCTAssertEqual(result, .badSignature)
        result = await outcome { $0 == FilterUpdater.fileURL ? broken : brokenSig }
        guard case .invalid = result else { return XCTFail("\(result)") }
        result = await outcome { _ in throw FilterTransportError.tooLarge }
        XCTAssertEqual(result, .invalid("Too large"))
        XCTAssertEqual(makeStore().lastChecked, clock)
        let last = clock
        result = await outcome { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(result, .network)
        XCTAssertEqual(makeStore().lastChecked, last, "a failed download is not a check")
        XCTAssertEqual(makeStore().active().version, 10)
    }

    func testRolledBackVersionIsNotDownloadedIntoUse() async throws {
        let store = makeStore()
        try install(11, store)
        _ = store.recordEmptyPage(version: 11, page: UUID())
        XCTAssertTrue(store.recordEmptyPage(version: 11, page: UUID()))
        await assertCheck(FilterUpdater(store: store, transport: StubTransport(answers(11))), .upToDate)
        XCTAssertEqual(store.active().version, 10)
    }

    func testSchedule() async {
        let transport = StubTransport { _ in throw URLError(.timedOut) }
        let updater = FilterUpdater(store: makeStore(), transport: transport)
        await assertCheck(updater, .network)
        await assertCheck(updater, .skipped(.tooSoon), "a failure waits too")
        clock += 19
        await assertCheck(updater, force: true, .skipped(.tooSoon))
        clock += 1
        await assertCheck(updater, force: true, .network)
        clock += 24 * 3600 - 1
        await assertCheck(FilterUpdater(store: makeStore(), transport: transport), .skipped(.tooSoon), "after a relaunch")
        clock += 1
        await assertCheck(updater, .network)

        updater.recordTrip()
        clock += 3599
        await assertCheck(updater, .skipped(.tooSoon))
        clock += 1
        await assertCheck(updater, .network)
        XCTAssertEqual(transport.requests.count, 4)

        clock -= 10 * 24 * 3600
        await assertCheck(updater, .network, "the phone's clock was moved back")
    }

    func testAnswerEndsTheHourlyChecks() async {
        let updater = FilterUpdater(store: makeStore(), transport: StubTransport(answers(10)))
        updater.recordTrip()
        await assertCheck(updater, .upToDate)
        clock += 3600
        await assertCheck(updater, .skipped(.tooSoon))
        updater.recordTrip()
        await assertCheck(updater, .upToDate)
    }

    func testNoRequestWhenOff() async {
        let never = StubTransport { XCTFail("Asked for \($0)"); throw URLError(.cancelled) }
        for force in [false, true] {
            await assertCheck(FilterUpdater(store: makeStore(keys: []), transport: never), force: force, .skipped(.notSetUp))
        }
        let store = makeStore(), updater = FilterUpdater(store: makeStore(), transport: never)
        store.updatesAutomatically = false
        updater.recordTrip()
        await assertCheck(updater, .skipped(.automaticOff))
        store.updatesAutomatically = true
        store.usesBundled = true
        for force in [false, true] { await assertCheck(updater, force: force, .skipped(.usingBundled)) }
        XCTAssertEqual(never.requests, [])
        XCTAssertNil(store.lastAttempt)
    }

    func testOneCheckAtATime() async {
        let transport = StubTransport(answers(11), delay: .milliseconds(200))
        let updater = FilterUpdater(store: makeStore(), transport: transport)
        async let first = updater.check(force: true)
        try? await Task.sleep(for: .milliseconds(50))
        clock += 60
        await assertCheck(updater, force: true, .skipped(.tooSoon))
        let outcome = await first
        XCTAssertEqual(outcome, .updated(11))
    }

    // MARK: - The request

    func testRequestSaysNothingAboutThePhone() async {
        let transport = StubTransport(answers(11))
        await assertCheck(FilterUpdater(store: makeStore(), transport: transport), force: true, .updated(11))
        XCTAssertEqual(transport.requests.map { $0.url!.absoluteString },
                       ["https://arteepa.github.io/nel/filters/v1/filters.json", "https://arteepa.github.io/nel/filters/v1/filters.json.sig"])
        for request in transport.requests {
            XCTAssertNil(request.url?.query())
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertEqual(request.timeoutInterval, 15)
            XCTAssertEqual(request.allHTTPHeaderFields, ["User-Agent": "nel", "Accept-Language": "en"])
        }
        let configuration = FilterDownload.configuration()
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.httpCookieAcceptPolicy, .never)
    }

    /// What `URLSession` really sends, header by header, to a server on this Mac.
    func testRequestOnTheWire() async throws {
        let server = try LocalServer()
        let port = try await server.start()
        defer { server.stop() }
        let session = URLSession(configuration: FilterDownload.configuration())
        defer { session.invalidateAndCancel() }
        for _ in 1...2 { // The server sets a cookie, which must not come back.
            _ = try await session.data(for: FilterUpdater.request(for: URL(string: "http://127.0.0.1:\(port)/filters.json")!))
        }
        XCTAssertEqual(server.received.count, 2)
        for text in server.received {
            let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
            XCTAssertEqual(lines.first, "GET /filters.json HTTP/1.1")
            let headers = Dictionary(lines.dropFirst().map { line in
                let parts = line.split(separator: ":", maxSplits: 1)
                return (parts[0].lowercased(), parts[1].trimmingCharacters(in: .whitespaces))
            }, uniquingKeysWith: { "\($0), \($1)" })
            XCTAssertEqual(headers["user-agent"], "nel")
            XCTAssertEqual(headers["accept-language"], "en")
            let generic: Set = ["host", "accept", "accept-encoding", "connection", "cache-control", "pragma", "priority", "user-agent", "accept-language"]
            XCTAssertEqual(Set(headers.keys).subtracting(generic), [], text)
        }
    }

    func testDownload() async throws {
        let download = FilterDownload(protocols: [StubProtocol.self])
        func fetch(_ path: String, limit: Int = 10, scheme: String = "https") async -> Result<Data, Error> {
            do {
                return .success(try await download.fetch(FilterUpdater.request(for: URL(string: "\(scheme)://filters.test\(path)")!), limit: limit))
            } catch { return .failure(error) }
        }
        var result = await fetch("/size/10")
        XCTAssertEqual(try result.get().count, 10)
        result = await fetch("/moved")
        XCTAssertEqual(try result.get().count, 5, "same host")
        for path in ["/size/11", "/announced"] {
            result = await fetch(path)
            XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? FilterTransportError, .tooLarge, path) }
        }
        for path in ["/missing", "/elsewhere", "/insecure"] {
            result = await fetch(path)
            XCTAssertThrowsError(try result.get(), path)
        }
        result = await fetch("/size/1", scheme: "http")
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? FilterTransportError, .refused) }
        XCTAssertEqual(StubProtocol.hosts, ["filters.test"], "never followed to another host")
    }

    // MARK: - Helpers

    private func makeStore(bundled: Int = 10, keys: [String]? = nil) -> FilterStore {
        FilterStore(directory: directory, defaults: defaults, bundled: set(bundled), keys: keys ?? [publicKey], now: { [unowned self] in clock })
    }

    private func set(_ version: Int) -> FilterSet { FilterSet(file: filterFile(version)) }

    private func filterFile(_ version: Int, filters: [String] = ["ig.old"]) -> FilterFile {
        let entries = filters.map { FilterEntry(id: $0, default: true, title: ["en": $0, "es": $0], detail: ["en": $0, "es": $0]) }
        let empty = SiteFilters(filters: [], routes: [], rules: [])
        return FilterFile(version: version, sites: ["instagram": SiteFilters(filters: entries, routes: [], rules: []), "x": empty])
    }

    private func file(_ version: Int, filters: [String] = ["ig.old"]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try! encoder.encode(filterFile(version, filters: filters))
    }

    private func sign(_ data: Data) -> Data { try! key.signature(for: data).base64EncodedData() + Data("\n".utf8) }

    @discardableResult
    private func install(_ version: Int, _ store: FilterStore, filters: [String] = ["ig.old"]) throws -> FilterSet {
        let data = file(version, filters: filters)
        return try store.install(data: data, signature: sign(data))
    }

    private func answers(_ version: Int) -> (URL) throws -> Data {
        let data = file(version), signature = sign(data)
        return { $0 == FilterUpdater.fileURL ? data : signature }
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).sorted()
    }

    private func contents() throws -> [String: Data] {
        try Dictionary(uniqueKeysWithValues: ["current.json", "current.sig", "previous.json", "previous.sig"].map {
            ($0, try Data(contentsOf: directory.appending(path: $0)))
        })
    }

    private func assertThrows(_ expected: FilterStore.InstallError, line: UInt = #line, _ work: () throws -> some Any) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? FilterStore.InstallError, expected, line: line) }
    }

    private func assertCheck(_ updater: FilterUpdater, force: Bool = false, _ expected: FilterUpdater.Outcome,
                             _ message: String = "", line: UInt = #line) async {
        let outcome = await updater.check(force: force)
        XCTAssertEqual(outcome, expected, message, line: line)
    }
}

private final class StubTransport: FilterTransport, @unchecked Sendable {
    private let answer: (URL) throws -> Data
    private let delay: Duration
    private(set) var requests: [URLRequest] = []
    private(set) var limits: [Int] = []

    init(_ answer: @escaping (URL) throws -> Data, delay: Duration = .zero) {
        self.answer = answer
        self.delay = delay
    }

    func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        requests.append(request)
        limits.append(limit)
        if delay > .zero { try await Task.sleep(for: delay) }
        return try answer(request.url!)
    }
}

private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var hosts: Set<String> = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, path = url.path()
        Self.hosts.insert(url.host()!)
        func answer(_ status: Int, _ size: Int, _ headers: [String: String] = [:]) {
            client?.urlProtocol(self, didReceive: response(status, headers), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(repeating: 65, count: size))
            client?.urlProtocolDidFinishLoading(self)
        }
        func redirect(_ target: String) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response(301, ["Location": target]))
            client?.urlProtocolDidFinishLoading(self)
        }
        switch path {
        case "/moved": redirect("https://filters.test/size/5")
        case "/elsewhere": redirect("https://other.test/size/5")
        case "/insecure": redirect("http://filters.test/size/5")
        case "/announced": answer(200, 1, ["Content-Length": "999"])
        case "/missing": answer(404, 1)
        default: answer(200, Int(url.lastPathComponent)!)
        }
    }

    private func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }
}

/// Keeps the text of each request and answers it with a cookie. Listens on this Mac only.
private final class LocalServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "nel.tests.server")
    private var texts: [String] = []

    var received: [String] { queue.sync { texts } }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            receive(connection, "")
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener.port!.rawValue); listener.stateUpdateHandler = nil
                case .failed(let error): continuation.resume(throwing: error); listener.stateUpdateHandler = nil
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ text: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return connection.cancel() }
            let text = text + String(decoding: data, as: UTF8.self)
            guard text.hasSuffix("\r\n\r\n") else { return receive(connection, text) }
            texts.append(text)
            let answer = "HTTP/1.1 200 OK\r\nSet-Cookie: id=1; Path=/\r\nETag: \"1\"\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
