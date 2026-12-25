import Foundation

enum L10n {
    /// The language the interface is in, for texts that come with the filters.
    static var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// For places that take a `String` instead of a localised key.
    static func string(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }
}
