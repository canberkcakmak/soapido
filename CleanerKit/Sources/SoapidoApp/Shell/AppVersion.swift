import Foundation

struct AppVersion: Equatable, Sendable {
    static let unknownMarker = "?"

    let shortVersion: String?
    let build: String?

    static let current = AppVersion(bundle: .main)

    init(bundle: Bundle) {
        self.init(
            shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    init(shortVersion: String?, build: String?) {
        self.shortVersion = Self.meaningful(shortVersion)
        self.build = Self.meaningful(build)
    }

    var displayShortVersion: String { shortVersion ?? Self.unknownMarker }

    var displayBuild: String { build ?? Self.unknownMarker }

    private static func meaningful(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}
