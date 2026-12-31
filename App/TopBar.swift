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
            menu
            Spacer(minLength: 0)
            reload
        }
        .overlay { siteMenu }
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
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Text(verbatim: model.selected.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                Text(time)
                    .font(.caption2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(timeIsShort ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, 16)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityLabel("bar.site")
        .accessibilityValue(Text(verbatim: model.selected.displayName) + Text(verbatim: ", ") + Text(time))
        .accessibilityShowsLargeContentViewer { Text(verbatim: model.selected.displayName) }
    }

    /// Time left today on the site with a limit, time spent today on one without.
    private var time: LocalizedStringKey {
        let status = model.usage(for: model.selected)
        guard let left = status.remainingMinutes else { return "bar.time.today \(TimeText.minutes(status.usedMinutes))" }
        return left > 0 ? "bar.time.left \(TimeText.minutes(left))" : "bar.time.up"
    }

    /// The last five minutes are in the accent colour. The number says the same.
    private var timeIsShort: Bool {
        model.usage(for: model.selected).remainingMinutes.map { $0 <= 5 } ?? false
    }

    /// The wordmark opens the menu. The arrow beside it says so, as the one by the site's name does.
    private var menu: some View {
        Menu {
            Section {
                Button("menu.back", systemImage: "chevron.backward", action: session.goBack)
                    .disabled(!session.canGoBack)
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
            HStack(spacing: 6) {
                Image("Wordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 36)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityLabel("bar.menu")
        .accessibilityShowsLargeContentViewer {
            Label("bar.menu", systemImage: "chevron.down")
        }
    }

    private var reload: some View {
        Button(action: session.reload) {
            Image(systemName: "arrow.clockwise")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityLabel("menu.reload")
        .accessibilityShowsLargeContentViewer {
            Label("menu.reload", systemImage: "arrow.clockwise")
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
