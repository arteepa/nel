import Foundation
import Observation
import NelCore

/// App-wide state: the site sessions, which one is showing, and the filter settings.
@MainActor @Observable
final class AppModel {
    /// Shared with `OpenSiteIntent`, which runs outside the view tree.
    static let shared = AppModel()

    private static let selectedKey = "selectedSite"
    private static let diagnosticsKey = "diagnostics.enabled"

    private(set) var selected: Site
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let store: FilterStore
    @ObservationIgnored private let updater: FilterUpdater
    @ObservationIgnored private var sessions: [Site: SiteSession] = [:]
    @ObservationIgnored private let usage: UsageStore
    /// When time was last counted. `nil` while it is not being counted.
    @ObservationIgnored private var lastTick: Date?
    /// In whole minutes, so views that read it redraw once a minute.
    private var usageStatus: [Site: UsageStore.Status] = [:]
    /// `SettingsStore` and `FilterStore` are not observable; reading this makes views follow their changes.
    private var settingsRevision = 0
    private(set) var isCheckingFilters = false
    /// Result of the last check asked for in Settings, until Settings closes.
    private(set) var filterCheck: FilterUpdater.Outcome?

    var diagnosticsEnabled: Bool {
        didSet {
            defaults.set(diagnosticsEnabled, forKey: Self.diagnosticsKey)
            Site.allCases.forEach(pushSettings)
        }
    }

    init(defaults: UserDefaults = .standard, environment: SessionEnvironment = .live,
         store: FilterStore? = nil, transport: any FilterTransport = FilterDownload(), usage: UsageStore? = nil) {
        self.defaults = defaults
        self.usage = usage ?? UsageStore(defaults: defaults)
        let store = store ?? FilterStore(defaults: defaults)
        self.store = store
        updater = FilterUpdater(store: store, transport: transport)
        let filters = store.active()
        settings = SettingsStore(defaults: defaults, filters: filters)
        selected = defaults.string(forKey: Self.selectedKey).flatMap(Site.init(rawValue:)) ?? .instagram
        diagnosticsEnabled = defaults.bool(forKey: Self.diagnosticsKey)

        for site in Site.allCases {
            let session = SiteSession(site: site, filters: filters, enabled: settings.enabled(for: site), debug: diagnosticsEnabled,
                                      dataStore: DataManager.store(for: site), environment: environment)
            session.onSwitchSite = { [weak self] site, url in self?.open(url, on: site) }
            session.onTrip = { [weak self] in self?.filtersTripped($0) }
            sessions[site] = session
        }
        settings.onChange = { [weak self] site in
            self?.settingsRevision += 1
            self?.pushSettings(to: site)
        }
        refreshUsage(at: .now)
    }

    var current: SiteSession { session(for: selected) }

    func session(for site: Site) -> SiteSession { sessions[site]! }

    func select(_ site: Site) {
        guard site != selected else { return }
        current.pauseMedia()
        selected = site
        defaults.set(site.rawValue, forKey: Self.selectedKey)
    }

    func open(_ url: URL, on site: Site) {
        select(site)
        session(for: site).open(url)
    }

    // MARK: - Time

    /// A gap longer than this was not spent looking at the site: the app was suspended in between.
    private static let longestTick: TimeInterval = 5

    func usage(for site: Site) -> UsageStore.Status { usageStatus[site]! }

    /// Called about once a second while the app is in front. `counting` is false when no site is showing.
    /// A site whose time is up is covered, so it counts no more.
    func tick(at now: Date = .now, counting: Bool) {
        if let lastTick, !usage(for: selected).isOver {
            let gap = now.timeIntervalSince(lastTick)
            if gap > 0, gap <= Self.longestTick { usage.add(gap, to: selected, at: now) }
        }
        lastTick = counting ? now : nil
        refreshUsage(at: now)
    }

    /// Minutes a day. `nil` is no limit.
    func limit(for site: Site) -> Int? {
        _ = usageStatus
        return usage.limit(for: site)
    }

    func setLimit(_ minutes: Int?, for site: Site) {
        usage.setLimit(minutes, for: site)
        refreshUsage(at: .now)
    }

    func addTime(to site: Site, at now: Date = .now) {
        usage.extend(site, at: now)
        refreshUsage(at: now)
    }

    func minutes(on site: Site, days: Int, ending now: Date = .now) -> Int {
        _ = usageStatus
        return Int(usage.total(for: site, days: days, ending: now) / 60)
    }

    private func refreshUsage(at now: Date) {
        for site in Site.allCases {
            let status = usage.status(for: site, at: now)
            guard status != usageStatus[site] else { continue }
            usageStatus[site] = status
            session(for: site).setCovered(status.isOver)
        }
    }

    // MARK: - Filters

    /// The set in use. An open page may still run the one before it, until its next full load.
    var filters: FilterSet {
        _ = settingsRevision
        return settings.filters
    }

    var canUpdateFilters: Bool { store.canUpdate }
    var filtersAreDownloaded: Bool { filters.version != store.bundled.version }

    var filtersLastChecked: Date? {
        _ = settingsRevision
        return store.lastChecked
    }

    var updatesFiltersAutomatically: Bool {
        get {
            _ = settingsRevision
            return store.updatesAutomatically
        }
        set {
            store.updatesAutomatically = newValue
            settingsRevision += 1
        }
    }

    var usesBundledFilters: Bool {
        get {
            _ = settingsRevision
            return store.usesBundled
        }
        set {
            store.usesBundled = newValue
            filterCheck = nil
            settingsRevision += 1
            useActiveFilters()
        }
    }

    func isNew(_ id: FilterID) -> Bool { store.newFilters(in: filters).contains(id) }

    func settingsClosed() {
        store.markSeen(filters)
        filterCheck = nil
        settingsRevision += 1
    }

    /// The updater decides whether it is time. With `force`, the person asked and gets an answer.
    func checkFilters(force: Bool = false) async {
        if force {
            isCheckingFilters = true
            filterCheck = nil
        }
        let outcome = await updater.check(force: force)
        if force {
            isCheckingFilters = false
            filterCheck = outcome
        }
        settingsRevision += 1
        useActiveFilters()
    }

    private func filtersTripped(_ trip: SiteSession.Trip) {
        if trip.emptiedPage, store.recordEmptyPage(version: trip.version, page: trip.page) { useActiveFilters() }
        updater.recordTrip()
        Task { await checkFilters() }
    }

    private func useActiveFilters() {
        let filters = store.active()
        guard filters != settings.filters else { return }
        settings.filters = filters
        settingsRevision += 1
        for site in Site.allCases {
            session(for: site).use(filters, enabled: settings.enabled(for: site), debug: diagnosticsEnabled)
        }
    }

    func isEnabled(_ id: FilterID) -> Bool {
        _ = settingsRevision
        return settings.isEnabled(id)
    }

    func setEnabled(_ on: Bool, for id: FilterID) {
        settings.setEnabled(on, for: id)
    }

    private func pushSettings(to site: Site) {
        session(for: site).apply(enabled: settings.enabled(for: site), debug: diagnosticsEnabled)
    }
}
