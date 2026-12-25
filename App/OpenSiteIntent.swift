import AppIntents
import SieveCore

/// The Shortcuts action behind "when Instagram opens, open it in Sieve".
struct OpenSiteIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.openSite.title"
    static let description = IntentDescription("intent.openSite.description")
    static let openAppWhenRun = true

    @Parameter(title: "bar.site")
    var site: SiteChoice

    static var parameterSummary: some ParameterSummary {
        Summary("intent.openSite.summary \(\.$site)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.select(site.site)
        return .result()
    }
}

enum SiteChoice: String, AppEnum {
    case instagram, x

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "bar.site"
    static let caseDisplayRepresentations: [SiteChoice: DisplayRepresentation] = [
        .instagram: "Instagram",
        .x: "X",
    ]

    var site: Site {
        switch self {
        case .instagram: .instagram
        case .x: .x
        }
    }
}
