import NelCore
import SwiftUI

/// Which filters are in use, and where they come from.
struct FiltersSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            version
            if model.canUpdateFilters {
                LabeledContent("filters.lastChecked") {
                    if let date = model.filtersLastChecked {
                        Text(date, format: .dateTime.day().month().hour().minute())
                    } else {
                        Text("filters.lastChecked.never")
                    }
                }
            }
            checkButton
            if model.canUpdateFilters {
                Toggle(isOn: $model.updatesFiltersAutomatically) {
                    label("filters.automatic", detail: "filters.automatic.detail")
                }
                .disabled(model.usesBundledFilters)
                Toggle(isOn: $model.usesBundledFilters) {
                    label("filters.useBundled", detail: "filters.useBundled.detail")
                }
            }
        } header: {
            Text("filters.title")
        } footer: {
            Text(model.canUpdateFilters ? "filters.footer" : "filters.unavailable")
        }
    }

    private var version: some View {
        let filters = model.filters
        let number = String(filters.version)
        let day = filters.date()?.formatted(.dateTime.day().month(.wide).year()) ?? number
        return VStack(alignment: .leading, spacing: 2) {
            LabeledContent("filters.version") {
                // Bug reports ask for it. Read digit by digit, not as two billion.
                Text(verbatim: number).monospacedDigit().speechSpellsOutCharacters().textSelection(.enabled)
            }
            detail(model.filtersAreDownloaded ? "filters.version.downloaded \(day)" : "filters.version.bundled \(day)")
        }
    }

    private var checkButton: some View {
        Button(action: check) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("filters.check")
                    if model.isCheckingFilters {
                        Spacer()
                        ProgressView().accessibilityLabel("filters.checking")
                    }
                }
                if let result { detail(result) }
            }
        }
        .disabled(!model.canUpdateFilters || model.usesBundledFilters || model.isCheckingFilters)
    }

    private func check() {
        Task {
            await model.checkFilters(force: true)
            if let result { AccessibilityNotification.Announcement(AttributedString(localized: result)).post() }
        }
    }

    private var result: String.LocalizationValue? {
        switch model.filterCheck {
        case .upToDate: "filters.result.upToDate"
        case .updated: "filters.result.updated"
        case .network: "filters.result.network"
        case .badSignature, .invalid: "filters.result.refused"
        case .notSaved: "filters.result.notSaved"
        case .skipped(.tooSoon): "filters.result.tooSoon"
        // The button is off in the other cases.
        case .skipped, nil: nil
        }
    }

    private func label(_ title: LocalizedStringKey, detail text: String.LocalizationValue) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            detail(text)
        }
    }

    private func detail(_ text: String.LocalizationValue) -> some View {
        Text(String(localized: text))
            .font(.footnote)
            // Inside a button, `.secondary` would be a dim version of the accent colour.
            .foregroundStyle(Color(.secondaryLabel))
            .fixedSize(horizontal: false, vertical: true)
    }
}
