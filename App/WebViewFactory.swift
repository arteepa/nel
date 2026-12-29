import NelCore
import UIKit
import WebKit

@MainActor
enum WebViewFactory {
    static let world = WKContentWorld.world(name: ScriptBuilder.worldName)

    static var safariSuffix: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "Version/\(version.majorVersion).\(version.minorVersion) Mobile/15E148 Safari/604.1"
    }

    static func make(site: Site, dataStore: WKWebsiteDataStore, script: WKUserScript?, handler: WKScriptMessageHandler) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.userContentController.add(WeakHandler(handler), contentWorld: world, name: ScriptBuilder.handlerName)
        if let script { configuration.userContentController.addUserScript(script) }

        // X sends the default web view to Safari, so there it gets Mobile Safari's suffix (the user's
        // decision, 2026-12-23). The other sites keep WebKit's default.
        if site == .x { configuration.applicationNameForUserAgent = safariSuffix }
        let webView = SiteWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.keyboardDismissMode = .interactive
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.underPageBackgroundColor = .systemBackground
        #if DEBUG
        webView.isInspectable = true
        #endif
        return webView
    }

    /// iOS draws its field bar (previous, next, done) over the page without telling the page, so it
    /// covered Instagram's message field. Without its Done button, dragging down onto the keyboard closes
    /// it: WebKit only does that when the page itself scrolls, and a chat scrolls inside the page.
    private final class SiteWebView: WKWebView, UIGestureRecognizerDelegate {
        override var inputAccessoryView: UIView? { nil }

        override init(frame: CGRect, configuration: WKWebViewConfiguration) {
            super.init(frame: frame, configuration: configuration)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            pan.cancelsTouchesInView = false
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not used") }

        /// In stories the view goes on behind the keyboard, so its own edge does not tell where the keyboard starts.
        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .changed, pan.location(in: self).y > keyboardLayoutGuide.layoutFrame.minY, pan.translation(in: self).y > 80 else { return }
            endEditing(true)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    /// The version of the filters a page runs, or 0 on a page without them.
    static let versionCall = "window.__nel&&__nel.version||0"

    static func userScript(for config: BridgeConfig, filters: FilterSet) -> WKUserScript? {
        do {
            // Only nel's own script world sees the version.
            let source = try ScriptBuilder.userScriptSource(config: config, filters: filters)
                + "\nif (window.__nel) __nel.version = \(filters.version);"
            return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
        } catch {
            // The scripts ship inside the app, so this is a packaging mistake. Navigation rules still apply.
            assertionFailure("Filter scripts are missing from the app bundle")
            return nil
        }
    }

    /// The content controller retains its handler, which would otherwise keep the session alive.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
