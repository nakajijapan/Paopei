import Foundation

enum L10n {
    #if SWIFT_PACKAGE
    static let bundle = Bundle.module

    // A SwiftPM executable has no app localizations of its own. Otherwise Foundation
    // can impose the executable’s fallback on its resource bundle.
    private static let stringsBundle: Bundle = {
        let fallback = bundle.developmentLocalization ?? "en"
        let supported = [fallback] + bundle.localizations.filter { $0 != fallback }
        guard let language = Bundle.preferredLocalizations(
            from: supported, forPreferences: Locale.preferredLanguages
        ).first, let url = bundle.url(forResource: language, withExtension: "lproj"),
              let localized = Bundle(url: url) else { return bundle }
        return localized
    }()
    #else
    static let bundle = Bundle.main
    private static let stringsBundle = bundle
    #endif

    /// Use Feature.screen.component.role keys, or Common for shared UI.
    static func text(_ key: String, _ arguments: CVarArg..., bundle: Bundle = stringsBundle) -> String {
        let value = bundle.localizedString(forKey: key, value: nil, table: nil)
        guard !arguments.isEmpty else { return value }
        return String(format: value, locale: Locale.current, arguments: arguments)
    }
}

/// Options that present a localized title independently of their identity.
protocol LocalizedOption: CaseIterable, Hashable, Identifiable {
    var title: String { get }
}
