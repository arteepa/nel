import AppIntents
import NelCore

/// The Shortcuts action behind "when Instagram opens, open it in nel".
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
    case instagram, x, tiktok

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "bar.site"
    static let caseDisplayRepresentations: [SiteChoice: DisplayRepresentation] = [
        .instagram: "Instagram",
        .x: "X",
        .tiktok: "TikTok",
    ]

    var site: Site {
        switch self {
        case .instagram: .instagram
        case .x: .x
        case .tiktok: .tiktok
        }
    }
}
