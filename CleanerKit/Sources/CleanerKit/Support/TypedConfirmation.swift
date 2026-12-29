import Foundation

public enum TypedConfirmation {
    public static func matches(
        _ typed: String,
        expected: String,
        locale: Locale = .current
    ) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).compare(
            expected,
            options: [.caseInsensitive, .diacriticInsensitive],
            range: nil,
            locale: locale
        ) == .orderedSame
    }
}
