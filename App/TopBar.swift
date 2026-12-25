import NelCore
import SwiftUI
import UniformTypeIdentifiers

struct TopBar: View {
    let model: AppModel
    @Binding var showsSettings: Bool
    @State private var asksSearch = false
    @State private var searchText = ""
    #if DEBUG
    @State private var asksURL = false
    @State private var urlText = ""
    #endif

    private var session: SiteSession { model.current }

    var body: some View {
        HStack(spacing: 8) {
            pasteButton
            Spacer(minLength: 0)
            siteMenu
            Spacer(minLength: 0)
            menu
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .background(.bar)
        .overlay(alignment: .bottom) { progressLine }
        .alert("search.title", isPresented: $asksSearch) {
            TextField("search.placeholder", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("common.cancel", role: .cancel) {}
            Button("search.go") {
                if let url = SiteLinks.searchX(searchText) { model.open(url, on: .x) }
            }
        }
        #if DEBUG
        .alert(Text(verbatim: "Open URL"), isPresented: $asksURL) {
            TextField(text: $urlText) { Text(verbatim: "https://") }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("common.cancel", role: .cancel) {}
            Button("common.ok") {
                if let target = SiteLinks.debugTarget(urlText) { model.open(target.url, on: target.site) }
            }
        }
        #endif
    }

    /// The current site's name opens the list, so the bar stays the same however many sites there are.
    private var siteMenu: some View {
        Menu {
            Picker("bar.site", selection: Binding(get: { model.selected }, set: model.select)) {
                ForEach(Site.allCases) { Text(verbatim: $0.displayName).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: model.selected.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityLabel("bar.site")
        .accessibilityValue(Text(verbatim: model.selected.displayName))
        .accessibilityShowsLargeContentViewer { Text(verbatim: model.selected.displayName) }
    }

    /// The system's own button, so iOS does not ask for permission and nel only sees the clipboard when it is tapped.
    private var pasteButton: some View {
        PasteButton(supportedContentTypes: [.url, .plainText]) { providers in
            Task { @MainActor in
                if let text = await Self.text(from: providers) { model.openPasted(text) }
            }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.capsule)
        // Grey, because iOS draws the icon in white and white on Tangerine is hard to read.
        .tint(Color(.systemGray5))
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityHint("bar.paste.hint")
    }

    private static func text(from providers: [NSItemProvider]) async -> String? {
        var parts: [String] = []
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self), let url = await load(URL.self, from: provider) {
                parts.append(url.absoluteString)
            } else if let text = await load(String.self, from: provider) {
                parts.append(text)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func load<T: _ObjectiveCBridgeable & Sendable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, _ in continuation.resume(returning: value) }
        }
    }

    private var menu: some View {
        Menu {
            Section {
                Button("menu.back", systemImage: "chevron.backward", action: session.goBack)
                    .disabled(!session.canGoBack)
                Button("menu.reload", systemImage: "arrow.clockwise", action: session.reload)
                Button("menu.home", systemImage: "house", action: session.goHome)
                if session.site == .x {
                    Button("menu.searchX", systemImage: "magnifyingglass") {
                        searchText = ""
                        asksSearch = true
                    }
                }
            }
            Section {
                Toggle("menu.pause", systemImage: "pause.circle",
                       isOn: Binding(get: { session.isPaused }, set: session.setPaused))
                Button("menu.settings", systemImage: "gearshape") { showsSettings = true }
            }
            #if DEBUG
            Section {
                Button { asksURL = true } label: { Label { Text(verbatim: "Open URL (debug)") } icon: { Image(systemName: "ladybug") } }
            }
            #endif
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("bar.menu")
        .accessibilityShowsLargeContentViewer {
            Label("bar.menu", systemImage: "ellipsis.circle")
        }
    }

    private var progressLine: some View {
        ZStack(alignment: .leading) {
            Divider().frame(maxWidth: .infinity)
            GeometryReader { proxy in
                Rectangle().fill(.tint)
                    .frame(width: proxy.size.width * session.progress)
                    .opacity(session.progress < 1 ? 1 : 0)
            }
            .frame(height: 2)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
