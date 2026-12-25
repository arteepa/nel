import Foundation

/// Filter toggles, stored in `UserDefaults` under "filter.<rawValue>". Use from the main thread.
public final class SettingsStore {
    private let defaults: UserDefaults

    /// Called after a filter's value actually changes, with the site it belongs to.
    public var onChange: ((Site) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isEnabled(_ id: FilterID) -> Bool {
        guard let info = FilterCatalog.info(for: id) else { return false }
        return defaults.object(forKey: key(id)) as? Bool ?? info.defaultOn
    }

    public func setEnabled(_ on: Bool, for id: FilterID) {
        guard let info = FilterCatalog.info(for: id), isEnabled(id) != on else { return }
        defaults.set(on, forKey: key(id))
        onChange?(info.site)
    }

    public func enabled(for site: Site) -> Set<FilterID> {
        Set(FilterCatalog.filters(for: site).map(\.id).filter(isEnabled))
    }

    private func key(_ id: FilterID) -> String { "filter.\(id.rawValue)" }
}
