import NelCore
import SwiftUI

struct RootView: View {
    let model: AppModel
    @State private var showsSettings = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var session: SiteSession { model.current }
    private var timeIsUp: Bool { model.usage(for: model.selected).isOver }

    var body: some View {
        @Bindable var session = session
        ZStack(alignment: .top) {
            WebViewContainer(webView: session.webView)
                .ignoresSafeArea(pageRegions, edges: pageEdges)
                .accessibilityHidden(session.failure != nil || timeIsUp)
            if timeIsUp {
                LimitView(model: model, site: session.site)
            } else if let failure = session.failure {
                FailureView(failure: failure, site: session.site, retry: session.retry) {
                    session.openHomeInSafari()
                }
            }
            if let toast = session.toast {
                ToastView(toast: toast)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(2))
                        session.dismissToast(toast.id)
                    }
            }
        }
        .animation(.snappy, value: session.toast)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                TopBar(model: model, showsSettings: $showsSettings)
                if session.isPaused { PausedBanner { session.setPaused(false) } }
            }
        }
        .sheet(isPresented: $showsSettings, onDismiss: model.settingsClosed) { SettingsView(model: model) }
        .alert("notice.sso.title", isPresented: $session.showsSignInNotice) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("notice.sso.message \(session.site.displayName)")
        }
        .onAppear(perform: start)
        .task(id: scenePhase == .active) { await countTime(inFront: scenePhase == .active) }
        .onChange(of: model.selected) { showSite() }
        .onChange(of: timeIsUp) { showSite() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            openRequestedSite()
            showSite()
            Task { await model.checkFilters() }
        }
    }

    /// TikTok puts its tab bar at the very bottom, under the home indicator, so its page ends above it.
    private var pageEdges: Edge.Set {
        session.site == .tiktok ? .horizontal : [.bottom, .horizontal]
    }

    /// The keyboard shrinks the page. Left at full height, WebKit scrolls it up and a chat's header is lost.
    /// A story keeps its height when the page shrinks, which puts its reply field under the keyboard, so there
    /// the page stays at full height and WebKit scrolls the field into view.
    private var pageRegions: SafeAreaRegions {
        session.diagnostics.route == .stories ? .all : .container
    }

    /// A covered site loads nothing until it has time again.
    private func showSite() {
        if !timeIsUp { model.current.activate() }
    }

    /// Time counts while a site is showing: the app in front and Settings closed.
    private func countTime(inFront: Bool) async {
        while inFront, !Task.isCancelled {
            model.tick(counting: !showsSettings)
            try? await Task.sleep(for: .seconds(1))
        }
        model.tick(counting: false)
    }

    private func start() {
        Task { await model.checkFilters() }
        #if DEBUG
        // simctl launch <device> local.nel.app -debugOpenURL https://x.com/explore
        if let text = UserDefaults.standard.string(forKey: "debugOpenURL"), let target = SiteLinks.debugTarget(text) {
            return model.open(target.url, on: target.site)
        }
        #endif
        openRequestedSite()
        showSite()
    }

    /// Shows the site whose block screen opened nel, if one did.
    private func openRequestedSite() {
        #if APP_LOCK
        guard let site = AppLock.shared.takeRequestedSite() else { return }
        showsSettings = false
        model.select(site)
        #endif
    }
}

private struct PausedBanner: View {
    let resume: () -> Void

    var body: some View {
        HStack {
            Label("banner.paused", systemImage: "pause.circle.fill")
                .font(.footnote)
            Spacer()
            Button("banner.resume", action: resume)
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct FailureView: View {
    let failure: SiteSession.Failure
    let site: Site
    let retry: () -> Void
    let openInSafari: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        } actions: {
            Button("error.retry", action: retry)
                .buttonStyle(.borderedProminent)
                // White on the light orange would be hard to read.
                .foregroundStyle(Color(.systemBackground))
            if failure == .sentToSafari { Button("error.safari.open", action: openInSafari) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    private var title: LocalizedStringKey {
        switch failure {
        case .load: "error.load.title \(site.displayName)"
        case .crashed: "error.crashed.title"
        case .redirectLoop: "error.loop.title"
        case .sentToSafari: "error.safari.title \(site.displayName)"
        }
    }

    private var message: LocalizedStringKey {
        switch failure {
        case .load: "error.load.message"
        case .crashed: "error.crashed.message"
        case .redirectLoop: "error.loop.message"
        case .sentToSafari: "error.safari.message \(site.displayName)"
        }
    }

    private var icon: String {
        switch failure {
        case .load: "wifi.exclamationmark"
        case .crashed: "exclamationmark.triangle"
        case .redirectLoop: "arrow.triangle.2.circlepath"
        case .sentToSafari: "safari"
        }
    }
}
