import Combine
import Dispatch
import FamilyControls
import ManagedSettings
import NelCore
import Observation

/// Puts the iOS block screen on the real apps. Only in the NelLock target: it needs a paid Apple team.
@MainActor @Observable
final class AppLock {
    static let shared = AppLock()

    @ObservationIgnored private let store = LockStore()
    @ObservationIgnored private let screenTime = ManagedSettingsStore()
    @ObservationIgnored private var statusChanges: AnyCancellable?
    private var isAllowed = false
    private var wantsLock: Bool
    private var apps: [Site: Set<ApplicationToken>]
    /// iOS refused, or the person did.
    private(set) var wasRefused = false

    private init() {
        wantsLock = store.isOn
        apps = Dictionary(uniqueKeysWithValues: Site.allCases.map { [store] in ($0, store.apps(for: $0)) })
        // The status can be wrong for a moment after launch, so follow it instead of reading it once.
        statusChanges = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in MainActor.assumeIsolated { self?.statusChanged(status) } }
    }

    var isOn: Bool { wantsLock && isAllowed }

    func apps(for site: Site) -> Set<ApplicationToken> { apps[site] ?? [] }

    func turnOn() async {
        wasRefused = false
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            isAllowed = true
            setWanted(true)
        } catch {
            wasRefused = true
        }
    }

    /// Keeps the chosen apps for the next time.
    func turnOff() { setWanted(false) }

    func setApps(_ chosen: Set<ApplicationToken>, for site: Site) {
        apps[site] = chosen
        // An app opens one site only: the last choice wins.
        for other in Site.allCases where other != site { apps[other]?.subtract(chosen) }
        for site in Site.allCases { store.setApps(apps(for: site), for: site) }
        apply()
    }

    /// The site of the block screen that opened nel, once.
    func takeRequestedSite() -> Site? { store.handoff.take() }

    private func setWanted(_ on: Bool) {
        wantsLock = on
        store.isOn = on
        apply()
    }

    private func statusChanged(_ status: AuthorizationStatus) {
        switch status {
        case .approved, .approvedWithDataAccess: isAllowed = true
        case .notDetermined, .denied: isAllowed = false
        @unknown default: isAllowed = false
        }
        if isOn { apply() }
    }

    private func apply() {
        let all = Site.allCases.reduce(into: Set<ApplicationToken>()) { $0.formUnion(apps(for: $1)) }
        // Only apps, never web domains: those could also block the pages inside nel.
        screenTime.shield.applications = isOn && !all.isEmpty ? all : nil
    }
}
