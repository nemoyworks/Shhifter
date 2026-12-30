import Foundation

enum L10n {
    private static let resourceBundle: Bundle = {
        // Prefer Contents/Resources in packaged .app, fall back to SwiftPM Bundle.module for tests.
        if Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil {
            return .main
        }
        return .module
    }()

    static func tr(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: resourceBundle, value: key, comment: "")
    }

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = tr(key)
        return String(format: format, locale: Locale.current, arguments: args)
    }
}
