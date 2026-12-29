import Foundation

/// Looks for newer filters. This and `FilterDownload` are the only code in the app that asks anything of a host
/// other than the sites themselves.
@MainActor
public final class FilterUpdater {
    public enum Outcome: Equatable, Sendable {
        /// No request was made.
        case skipped(Reason)
        case upToDate
        case updated(Int)
        case badSignature
        case invalid(String)
        case notSaved
        case network

        public enum Reason: Equatable, Sendable { case notSetUp, usingBundled, automaticOff, tooSoon }
    }

    static let fileURL = URL(string: "https://arteepa.github.io/nel/filters/v1/filters.json")!
    static let signatureURL = URL(string: "https://arteepa.github.io/nel/filters/v1/filters.json.sig")!
    static let maxSignatureBytes = 1024
    nonisolated static let timeout: TimeInterval = 15

    private static let dailyGap: TimeInterval = 24 * 60 * 60
    private static let gapAfterTrip: TimeInterval = 60 * 60
    private static let forcedGap: TimeInterval = 20

    private let store: FilterStore
    private let transport: any FilterTransport
    private var isChecking = false

    public init(store: FilterStore, transport: any FilterTransport = FilterDownload()) {
        self.store = store
        self.transport = transport
    }

    /// Until the next check that gets an answer, checks may run every hour instead of every day.
    public func recordTrip() { store.recordTrip() }

    /// Safe to call at any time: it decides by itself whether to make a request.
    /// - force: the person asked. Ignores the automatic switch and the schedule.
    public func check(force: Bool) async -> Outcome {
        if let reason = reasonToSkip(force: force) { return .skipped(reason) }
        isChecking = true
        defer { isChecking = false }
        // Before the request, so that a failure also waits for its turn.
        store.recordAttempt()
        do {
            let data = try await transport.fetch(Self.request(for: Self.fileURL), limit: FilterStore.maxFileBytes)
            let signature = try await transport.fetch(Self.request(for: Self.signatureURL), limit: Self.maxSignatureBytes)
            store.recordAnswer()
            return .updated(try store.install(data: data, signature: signature).version)
        } catch let error as FilterStore.InstallError {
            return switch error {
            case .badSignature: .badSignature
            case .invalid(let reason): .invalid(reason)
            case .notNewer, .rejected: .upToDate
            case .notSaved: .notSaved
            }
        } catch FilterTransportError.tooLarge {
            store.recordAnswer()
            return .invalid("Too large")
        } catch {
            return .network
        }
    }

    private func reasonToSkip(force: Bool) -> Outcome.Reason? {
        if !store.canUpdate { return .notSetUp }
        if store.usesBundled { return .usingBundled }
        if !force && !store.updatesAutomatically { return .automaticOff }
        if isChecking { return .tooSoon }
        guard let last = store.lastAttempt else { return nil }
        let elapsed = store.now().timeIntervalSince(last)
        let gap = force ? Self.forcedGap : store.hasTripped ? Self.gapAfterTrip : Self.dailyGap
        // Negative when the phone's clock was moved back. Waiting could then take years.
        return (0..<gap).contains(elapsed) ? .tooSoon : nil
    }

    /// The whole request: the same for every phone and every version of the app.
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue("nel", forHTTPHeaderField: "User-Agent")
        // Otherwise iOS sends the phone's list of languages.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }
}

public protocol FilterTransport: Sendable {
    /// The body of a 200 answer. Throws `FilterTransportError.tooLarge` as soon as it passes `limit` bytes.
    func fetch(_ request: URLRequest, limit: Int) async throws -> Data
}

public enum FilterTransportError: Error { case refused, tooLarge }

/// One session per download, with no cookies, cache or credentials, and nothing shared with the web views.
public struct FilterDownload: FilterTransport {
    private let protocols: [AnyClass]?

    public init() { protocols = nil }
    /// Lets tests answer in place of the network.
    init(protocols: [AnyClass]) { self.protocols = protocols }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = FilterUpdater.timeout
        configuration.timeoutIntervalForResource = FilterUpdater.timeout
        return configuration
    }

    public func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        guard request.url?.scheme == "https" else { throw FilterTransportError.refused }
        let configuration = Self.configuration()
        if let protocols { configuration.protocolClasses = protocols }
        let session = URLSession(configuration: configuration, delegate: SameHost(), delegateQueue: nil)
        // Also stops a download that is still running.
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FilterTransportError.refused }
        guard response.expectedContentLength <= Int64(limit) else { throw FilterTransportError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw FilterTransportError.tooLarge }
            data.append(byte)
        }
        return data
    }

    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let isSame = request.url?.scheme == "https" && request.url?.host() == task.originalRequest?.url?.host()
            // Refused: the task then ends with the redirect itself, which is not a 200.
            completionHandler(isSame ? request : nil)
        }
    }
}
