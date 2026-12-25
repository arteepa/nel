import SieveCore
import SwiftUI

/// Rule ids and counts only, shown on this screen and never stored or sent.
struct DiagnosticsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("diagnostics.toggle", isOn: $model.diagnosticsEnabled)
            } footer: {
                Text("diagnostics.footer")
            }
            ForEach(Site.allCases) { site in
                let diagnostics = model.session(for: site).diagnostics
                Section {
                    LabeledContent("diagnostics.route", value: diagnostics.route?.rawValue ?? "–")
                    LabeledContent("diagnostics.tripped", value: diagnostics.tripped ?? "–")
                    LabeledContent("diagnostics.refused", value: diagnostics.refused ?? "–")
                    ForEach(diagnostics.stats.sorted { $0.key < $1.key }, id: \.key) { rule, count in
                        LabeledContent(rule, value: count, format: .number)
                            .font(.callout.monospaced())
                    }
                } header: {
                    Text(verbatim: site.displayName)
                }
            }
        }
        .navigationTitle("diagnostics.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}
