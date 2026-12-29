import Foundation

public enum SecurityGroup {
    public static let protection = "security.group.protection"
    public static let applications = "security.group.applications"
    public static let persistence = "security.group.persistence"
    public static let recent = "security.group.recent"
    public static let notes = "security.group.notes"
}

public enum SecurityCount {
    public static let examined = "security.count.examined"
    public static let unvouched = "security.count.unvouched"
    public static let recent = "security.count.recent"
    public static let flagged = "security.count.flagged"
}

public enum SecurityCatalogue {
    public static let recentWindow: TimeInterval = 30 * 24 * 60 * 60

    public static func applicationDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/")
    ) -> [URL] {
        [
            systemRoot.appendingPathComponent("Applications"),
            homeDirectory.appendingPathComponent("Applications"),
        ]
    }

    public static let applicationDepth = 1

    static let alteredContentStatuses: Set<Int32> = [
        -67054, // errSecCSBadResource
        -67055, // errSecCSResourcesInvalid
        -67057, // errSecCSResourcesNotSealed
    ]

    static let missingContentStatus: Int32 = -67056 // errSecCSResourcesNotFound

    static func isSealStatus(_ status: Int32) -> Bool {
        alteredContentStatuses.contains(status) || status == missingContentStatus
    }

    static let notarisedRequirement = "notarized"

    public static func isRecent(_ date: Date?, now: Date) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) <= recentWindow && date <= now
    }
}
