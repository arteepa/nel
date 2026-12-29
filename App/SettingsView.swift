import NelCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var siteToClear: Site?
    @State private var clearing: Site?
    #if APP_LOCK
    @State private var choosingApp: Site?
    #endif

    var body: some View {
        NavigationStack {
            Form {
                #if APP_LOCK
                AppLockSection(lock: .shared, choosing: $choosingApp)
                #endif
                ForEach(Site.allCases) { site in
                    Section {
                        ForEach(model.filters.filters(for: site)) { FilterRow(model: model, info: $0) }
                        clearButton(for: site)
                    } header: {
                        Text(verbatim: site.displayName)
                    }
                }
                FiltersSection(model: model)
                Section {
                    NavigationLink("diagnostics.title") { DiagnosticsView(model: model) }
                } footer: {
                    Text("settings.footer")
                }
            }
            #if APP_LOCK
            .appLockPicker(for: $choosingApp, lock: .shared)
            #endif
            .navigationTitle("settings.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } }
            }
            .alert(
                Text("clear.title \(siteToClear?.displayName ?? "")"),
                isPresented: Binding(get: { siteToClear != nil }, set: { if !$0 { siteToClear = nil } }),
                presenting: siteToClear
            ) { site in
                Button("common.cancel", role: .cancel) {}
                Button("clear.confirm", role: .destructive) { clear(site) }
            } message: { site in
                Text("clear.message \(site.displayName)")
            }
        }
    }

    private func clearButton(for site: Site) -> some View {
        Button(role: .destructive) { siteToClear = site } label: {
            HStack {
                Text("clear.button")
                if clearing == site {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(clearing != nil)
        .accessibilityHint(Text(verbatim: site.displayName))
    }

    private func clear(_ site: Site) {
        clearing = site
        Task {
            await model.session(for: site).signOutAndClearData()
            clearing = nil
        }
    }
}

private struct FilterRow: View {
    let model: AppModel
    let info: FilterInfo

    var body: some View {
        Toggle(isOn: Binding(get: { model.isEnabled(info.id) }, set: { model.setEnabled($0, for: info.id) })) {
            VStack(alignment: .leading, spacing: 2) {
                title
                Text(verbatim: info.detail(for: L10n.language))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One text, so that the mark wraps with the title at large sizes and VoiceOver reads both.
    private var title: Text {
        let title = Text(verbatim: info.title(for: L10n.language))
        guard model.isNew(info.id) else { return title }
        return title + Text(verbatim: "  ") + Text("filters.new").font(.caption.weight(.semibold)).foregroundStyle(.tint)
    }
}
