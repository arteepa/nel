import NelCore
import SwiftUI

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
            wordmark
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

    /// As wide as the menu button with its margin, so the site's name stays centred.
    private var wordmark: some View {
        Image("Wordmark")
            .resizable()
            .scaledToFit()
            .frame(width: 36)
            .padding(.leading, 8)
            .accessibilityHidden(true)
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
