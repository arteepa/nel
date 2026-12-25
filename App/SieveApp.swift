import SwiftUI

@main
struct SieveApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            if Self.isHostingTests {
                Color.clear
            } else {
                RootView(model: model)
            }
        }
    }

    /// Unit tests build their own sessions; the host app must not load the real sites meanwhile.
    private static var isHostingTests: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }
}
