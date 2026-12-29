import Foundation

public enum InterfaceDirection {
    public static var isRightToLeft: Bool { isRightToLeft(in: localizationBundle) }

    static func isRightToLeft(in bundle: Bundle) -> Bool {
        guard let localization = Bundle.preferredLocalizations(from: bundle.localizations).first
        else { return false }
        return isRightToLeft(languageIdentifier: localization)
    }

    public static func isRightToLeft(languageIdentifier: String) -> Bool {
        Locale.Language(identifier: languageIdentifier).characterDirection == .rightToLeft
    }
}
