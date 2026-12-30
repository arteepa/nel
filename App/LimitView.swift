import NelCore
import SwiftUI

/// Covers a site whose time for today is up.
struct LimitView: View {
    let model: AppModel
    let site: Site
    /// Seconds until more time can be asked for, so that asking is a decision and not a reflex.
    @State private var wait = LimitView.waitLength

    private static let waitLength = 10

    private var status: UsageStore.Status { model.usage(for: site) }

    var body: some View {
        ContentUnavailableView {
            Label("limit.title \(site.displayName)", systemImage: "hourglass.bottomhalf.filled")
        } description: {
            Text("limit.message \(TimeText.minutes(status.limitMinutes ?? 0))")
            if status.extensions > 0 {
                Text("limit.extra \(TimeText.minutes(status.extensions * UsageStore.extensionMinutes))")
            }
        } actions: {
            Button("limit.more") { model.addTime(to: site) }
                .buttonStyle(.borderedProminent)
                // White on the light orange would be hard to read.
                .foregroundStyle(Color(.systemBackground))
                .disabled(wait > 0)
            Text("limit.wait \(wait)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .opacity(wait > 0 ? 1 : 0)
                .accessibilityHidden(wait == 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task(id: site) {
            wait = Self.waitLength
            while wait > 0 {
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                wait -= 1
            }
        }
    }
}

enum TimeText {
    /// "25 min", "1 hr, 5 min", in the language of the interface.
    static func minutes(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated).locale(Locale(identifier: L10n.language)))
    }
}
