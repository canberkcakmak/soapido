import Foundation

public struct FileAge: Sendable, Equatable {
    public let date: Date
    public let usedModificationDate: Bool
}

public enum FileAgeReader {
    public static func age(of url: URL) -> FileAge? {
        // Built from the path: a URL caches resource values and shares them with its copies.
        let fresh = URL(fileURLWithPath: url.path)
        if let added = try? fresh.resourceValues(forKeys: [.addedToDirectoryDateKey])
            .addedToDirectoryDate {
            return FileAge(date: added, usedModificationDate: false)
        }
        guard let modified = FileDates.modificationDate(of: url) else { return nil }
        return FileAge(date: modified, usedModificationDate: true)
    }
}
