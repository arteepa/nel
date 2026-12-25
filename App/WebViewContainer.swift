import SwiftUI
import WebKit

/// Makes the app's window always dark while the sites follow the iPhone's light or dark setting. The window
/// scene still carries that setting, so this view passes it on to the web view inside. SwiftUI's
/// `preferredColorScheme` can't be used for this: it changes the scene too, and the sites turn dark.
final class SystemStyleView: UIView {
    private var registration: (any UITraitChangeRegistration)?
    private weak var scene: UIWindowScene?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window?.overrideUserInterfaceStyle = .dark
        guard let current = window?.windowScene, current !== scene else { return }
        if let registration { scene?.unregisterForTraitChanges(registration) }
        scene = current
        registration = current.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
            self?.overrideUserInterfaceStyle = scene.traitCollection.userInterfaceStyle
        }
        overrideUserInterfaceStyle = current.traitCollection.userInterfaceStyle
    }
}

/// Shows whichever web view it is given. The sessions own the views, so switching keeps both alive.
struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView?

    func makeUIView(context: Context) -> UIView {
        let view = SystemStyleView()
        view.backgroundColor = .systemBackground
        return view
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard container.subviews.first !== webView else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        guard let webView else { return }
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}
