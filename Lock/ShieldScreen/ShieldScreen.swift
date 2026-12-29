import ManagedSettings
import ManagedSettingsUI
import UIKit

/// What the block screen says. iOS draws it.
final class ShieldScreen: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        screen(for: application)
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        screen(for: application)
    }

    private func screen(for application: Application) -> ShieldConfiguration {
        let site = application.token.flatMap(LockStore().site)
        let ink = UIColor(red: 20 / 255, green: 20 / 255, blue: 22 / 255, alpha: 1)
        let tangerine = UIColor(red: 1, green: 160 / 255, blue: 99 / 255, alpha: 1)
        let title = site.map { String(localized: "shield.title \($0.displayName)") } ?? String(localized: "shield.title.other")
        let open = String(localized: site == nil ? "shield.open.other" : "shield.open")
        return ShieldConfiguration(
            backgroundColor: ink,
            icon: UIImage(named: "ShieldIcon"),
            title: .init(text: title, color: .white),
            // iOS sets the two texts tight and has no setting for it, so an empty line separates them.
            subtitle: .init(text: "\n" + String(localized: "shield.subtitle"), color: UIColor(white: 1, alpha: 0.7)),
            // Pure black: the glass button turns any other dark colour pale or white (iOS 27).
            primaryButtonLabel: .init(text: open, color: .black),
            primaryButtonBackgroundColor: tangerine,
            secondaryButtonLabel: .init(text: String(localized: "shield.close"), color: tangerine)
        )
    }
}
