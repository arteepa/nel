import Foundation

enum L10n {
    /// For keys known only at run time, such as `FilterInfo.titleKey`.
    static func string(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }
}
