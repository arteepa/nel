import SieveCore
import WebKit

/// Each site has its own persistent store, so signing out of one never touches the other.
@MainActor
enum DataManager {
    static func store(for site: Site) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: site.dataStoreID)
    }

    static func clear(_ store: WKWebsiteDataStore) async {
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}
