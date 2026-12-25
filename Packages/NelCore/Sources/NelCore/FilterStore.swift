import Foundation

/// The downloaded filters on disk, and what is remembered about them. The rules are in `docs/PLAN.md`
/// section 17, "App behaviour". Nothing in here makes a request.
@MainActor
public final class FilterStore {
    public enum InstallError: Error, Equatable, Sendable {
        case badSignature
        /// Too large, or refused by `FilterValidator`.
        case invalid(String)
        case notNewer(Int)
        /// Rolled back on this phone before.
        case rejected(Int)
        case notSaved
    }

    static let maxFileBytes = 256 * 1024
    private static let probationTime: TimeInterval = 24 * 60 * 60
    private static let maxEmptyPages = 2

    private enum Key {
        static let state = "filters.state"
        static let automatic = "filters.automatic"
        static let useBundled = "filters.useBundled"
    }

    private enum Slot: String, CaseIterable { case current, previous }

    private struct Cached {
        let data: Data
        let signature: Data
        let set: FilterSet
    }

    private struct State: Codable {
        struct Probation: Codable {
            let version: Int
            let start: Date
            var emptyPages = 0
        }

        var lastAttempt: Date?
        var lastChecked: Date?
        var lastUpdated: Date?
        /// A rule tripped and no check has got an answer since.
        var tripped: Bool?
        var rejected: Set<Int> = []
        var probation: Probation?
        var known: Set<FilterID> = []
    }

    public let bundled: FilterSet
    let keys: [String]
    let now: () -> Date
    private let directory: URL
    private let defaults: UserDefaults
    private var state: State { didSet { defaults.set(try? JSONEncoder().encode(state), forKey: Key.state) } }
    private var lastEmptyPage: UUID?

    public init(directory: URL = .applicationSupportDirectory.appending(path: "Filters"), defaults: UserDefaults = .standard,
                bundled: FilterSet = .bundled, keys: [String] = FilterSignature.publicKeys, now: @escaping () -> Date = { Date() }) {
        self.directory = directory
        self.defaults = defaults
        self.bundled = bundled
        self.keys = keys
        self.now = now
        state = defaults.data(forKey: Key.state).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        // What ships with the app is never "new", on the first launch or after an app update.
        state.known.formUnion(Self.ids(in: bundled))
    }

    // MARK: - Choices

    public var updatesAutomatically: Bool {
        get { defaults.object(forKey: Key.automatic) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.automatic) }
    }

    /// Off by default. The downloaded filters stay on disk, for when it is turned off again.
    public var usesBundled: Bool {
        get { defaults.bool(forKey: Key.useBundled) }
        set { defaults.set(newValue, forKey: Key.useBundled) }
    }

    /// False in a build without public keys: nothing could be verified, so nothing is downloaded.
    public var canUpdate: Bool { !keys.isEmpty }

    // MARK: - The set in use

    /// The downloaded set when it still passes every check and is newer than the bundled one.
    public func active() -> FilterSet { usesBundled ? bundled : newest().set }

    private func newest() -> (set: FilterSet, cached: Cached?) {
        guard let cached = cached(), cached.set.version > bundled.version else { return (bundled, nil) }
        return (cached.set, cached)
    }

    /// The previous file also stands in for a current one that is gone: rolled back, or half written.
    private func cached() -> Cached? { load(.current) ?? load(.previous) }

    /// Checked again every time, since a new build may have other keys or limits. A file that no longer passes is deleted.
    private func load(_ slot: Slot) -> Cached? {
        guard let data = try? Data(contentsOf: url(slot, "json")), let signature = try? Data(contentsOf: url(slot, "sig")) else { return nil }
        guard case .success(let set) = check(data, signature), !state.rejected.contains(set.version) else {
            delete(slot)
            return nil
        }
        return Cached(data: data, signature: signature, set: set)
    }

    private func check(_ data: Data, _ signature: Data) -> Result<FilterSet, InstallError> {
        guard data.count <= Self.maxFileBytes else { return .failure(.invalid("Too large")) }
        guard FilterSignature.verify(data, signature: signature, keys: keys) else { return .failure(.badSignature) }
        do { return .success(FilterSet(file: try FilterValidator.validate(data))) } catch { return .failure(.invalid("\(error)")) }
    }

    // MARK: - Install and roll back

    /// Throws `InstallError`, and then the files are as they were.
    /// - data: the exact bytes that were downloaded; - signature: the contents of the `.sig` file.
    @discardableResult
    public func install(data: Data, signature: Data) throws -> FilterSet {
        let set = try check(data, signature).get()
        let old = newest()
        guard !state.rejected.contains(set.version) else { throw InstallError.rejected(set.version) }
        guard set.version > old.set.version else { throw InstallError.notNewer(set.version) }

        var files: [(slot: Slot, name: String, data: Data)] = []
        if let cached = old.cached { files += [(.previous, "json", cached.data), (.previous, "sig", cached.signature)] }
        files += [(.current, "json", data), (.current, "sig", signature)]
        do {
            // Everything that can run out of space happens before the first file is replaced.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in files { try file.data.write(to: temporary(file.slot, file.name)) }
            // `previous` first: interrupted at any point, one of the two pairs is whole, and `load` drops the other.
            for file in files {
                guard rename(temporary(file.slot, file.name).path(percentEncoded: false),
                             url(file.slot, file.name).path(percentEncoded: false)) == 0 else { throw InstallError.notSaved }
            }
        } catch {
            for file in files { try? FileManager.default.removeItem(at: temporary(file.slot, file.name)) }
            throw InstallError.notSaved
        }
        state.probation = .init(version: set.version, start: now())
        state.lastUpdated = now()
        return set
    }

    /// Call when the watchdog finds that the filters emptied a page. The second page in the first 24 hours of a
    /// downloaded version sends the app back to the one before, for good.
    /// - version: the set that page runs, which after an update can be older than the active one.
    /// - page: one value per full page load. Several trips on the same page count once.
    /// - Returns: true after a rollback. `active()` is then another set.
    public func recordEmptyPage(version: Int, page: UUID) -> Bool {
        guard !usesBundled, newest().cached?.set.version == version, let probation = state.probation, probation.version == version,
              now().timeIntervalSince(probation.start) < Self.probationTime, page != lastEmptyPage else { return false }
        lastEmptyPage = page
        guard probation.emptyPages + 1 >= Self.maxEmptyPages else {
            state.probation?.emptyPages += 1
            return false
        }
        state.rejected.insert(version)
        state.probation = nil
        return true // `load` now deletes the file.
    }

    // MARK: - Checks

    /// When the published filters were last looked at, whatever the result. A failed download does not count.
    public var lastChecked: Date? { state.lastChecked }
    public var lastUpdated: Date? { state.lastUpdated }

    var lastAttempt: Date? { state.lastAttempt }
    var hasTripped: Bool { state.tripped ?? false }

    func recordAttempt() { state.lastAttempt = now() }
    func recordTrip() { if !hasTripped { state.tripped = true } }
    func recordAnswer() {
        state.lastChecked = now()
        state.tripped = nil
    }

    // MARK: - New filters

    /// Filters that came with a download and have not been in an open Settings screen yet.
    public func newFilters(in set: FilterSet) -> Set<FilterID> { Self.ids(in: set).subtracting(state.known) }

    public func markSeen(_ set: FilterSet) {
        guard !newFilters(in: set).isEmpty else { return }
        state.known.formUnion(Self.ids(in: set))
    }

    private static func ids(in set: FilterSet) -> Set<FilterID> {
        Set(Site.allCases.flatMap(set.filters(for:)).map(\.id))
    }

    // MARK: - Files

    private func url(_ slot: Slot, _ name: String) -> URL { directory.appending(path: "\(slot.rawValue).\(name)") }
    private func temporary(_ slot: Slot, _ name: String) -> URL { directory.appending(path: "\(slot.rawValue).\(name).new") }
    private func delete(_ slot: Slot) {
        for name in ["json", "sig"] { try? FileManager.default.removeItem(at: url(slot, name)) }
    }
}

public extension FilterSet {
    /// The day in a YYYYMMDDNN version, at the start of that day in `calendar`'s time zone.
    func date(in calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let day = version / 100
        let parts = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100)
        guard parts.year! >= 2000, let date = calendar.date(from: parts),
              calendar.dateComponents([.year, .month, .day], from: date) == parts else { return nil }
        return date
    }
}
