import Foundation
import Observation
import NelCore

/// App-wide state: the two site sessions, which one is showing, and the filter settings.
@MainActor @Observable
final class AppModel {
    /// Shared with `OpenSiteIntent`, which runs outside the view tree.
    static let shared = AppModel()

    private static let selectedKey = "selectedSite"
    private static let diagnosticsKey = "diagnostics.enabled"

    private(set) var selected: Site
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var sessions: [Site: SiteSession] = [:]
    /// `SettingsStore` is not observable; reading this makes views follow its changes.
    private var settingsRevision = 0

    var diagnosticsEnabled: Bool {
        didSet {
            defaults.set(diagnosticsEnabled, forKey: Self.diagnosticsKey)
            Site.allCases.forEach(pushSettings)
        }
    }

    init(defaults: UserDefaults = .standard, environment: SessionEnvironment = .live) {
        self.defaults = defaults
        settings = SettingsStore(defaults: defaults)
        selected = defaults.string(forKey: Self.selectedKey).flatMap(Site.init(rawValue:)) ?? .instagram
        diagnosticsEnabled = defaults.bool(forKey: Self.diagnosticsKey)

        for site in Site.allCases {
            let session = SiteSession(site: site, enabled: settings.enabled(for: site), debug: diagnosticsEnabled,
                                      dataStore: DataManager.store(for: site), environment: environment)
            session.onSwitchSite = { [weak self] site, url in self?.open(url, on: site) }
            sessions[site] = session
        }
        settings.onChange = { [weak self] site in
            self?.settingsRevision += 1
            self?.pushSettings(to: site)
        }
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

    /// Opens the link in pasted text, or says there is none.
    func openPasted(_ text: String) {
        guard let target = SiteLinks.target(in: text) else {
            return current.showToast(L10n.string("toast.noLink"))
        }
        open(target.url, on: target.site)
    }

    var filters: FilterSet { settings.filters }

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
