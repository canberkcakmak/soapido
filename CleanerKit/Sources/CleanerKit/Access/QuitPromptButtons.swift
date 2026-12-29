import Foundation

public struct QuitPromptButtons: Sendable, Equatable {
    public let reopen: String
    public let later: String

    static let tablePath =
        "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable"
    static let reopenKey = "QUIT_APP"
    static let laterKey = "QUIT_LATER"
    static let provenanceKey = "LocProvenance"

    public init(reopen: String, later: String) {
        self.reopen = reopen
        self.later = later
    }

    public static func system() -> QuitPromptButtons? {
        guard let data = FileManager.default.contents(atPath: tablePath) else { return nil }
        return resolve(tableData: data, languages: systemLanguages())
    }

    static func resolve(tableData: Data, languages: [String]) -> QuitPromptButtons? {
        let table: [String: Any]
        do {
            guard let decoded = try PropertyListSerialization.propertyList(from: tableData, format: nil)
                as? [String: Any] else { return nil }
            table = decoded
        } catch {
            CleanerLog.app.error("quit prompt table unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let available = table.keys.filter { $0 != provenanceKey && table[$0] is [String: Any] }
        guard let language = Bundle.preferredLocalizations(from: available, forPreferences: languages).first,
              let strings = table[language] as? [String: Any],
              let reopen = strings[reopenKey] as? String,
              let later = strings[laterKey] as? String
        else { return nil }
        return QuitPromptButtons(reopen: reopen, later: later)
    }

    /// The system's languages: the sheet belongs to System Settings.
    static func systemLanguages() -> [String] {
        CFPreferencesCopyValue(
            "AppleLanguages" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String] ?? Locale.preferredLanguages
    }
}
