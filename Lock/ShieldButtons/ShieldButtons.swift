import ManagedSettings
import NelCore

/// What the buttons of the block screen do.
final class ShieldButtons: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        guard case .primaryButtonPressed = action else { return completionHandler(.close) }
        let store = LockStore()
        // Written before nel opens, which reads it as it comes to the front.
        store.handoff.leave(store.site(for: application))
        completionHandler(.openParentalControlsApp)
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(.close)
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(.close)
    }
}
