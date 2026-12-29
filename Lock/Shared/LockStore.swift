import Foundation
import ManagedSettings
import NelCore

/// Which apps stand for each site, in the app group that nel shares with its two extensions.
/// iOS gives opaque tokens, not names: nel never learns which app was chosen.
struct LockStore {
    private static let onKey = "lock.on"

    let defaults: UserDefaults

    init() {
        let group = Bundle.main.object(forInfoDictionaryKey: "NelAppGroup") as? String
        defaults = group.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    var handoff: SiteHandoff { SiteHandoff(defaults: defaults) }

    var isOn: Bool {
        get { defaults.bool(forKey: Self.onKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.onKey) }
    }

    func apps(for site: Site) -> Set<ApplicationToken> {
        guard let data = defaults.data(forKey: key(site)) else { return [] }
        return (try? JSONDecoder().decode(Set<ApplicationToken>.self, from: data)) ?? []
    }

    func setApps(_ apps: Set<ApplicationToken>, for site: Site) {
        defaults.set(try? JSONEncoder().encode(apps), forKey: key(site))
    }

    func site(for app: ApplicationToken) -> Site? {
        Site.allCases.first { apps(for: $0).contains(app) }
    }

    private func key(_ site: Site) -> String { "lock.apps.\(site.rawValue)" }
}
