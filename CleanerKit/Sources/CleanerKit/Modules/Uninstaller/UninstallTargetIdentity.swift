import Foundation

public enum UninstallTargetIdentity {
    public static func fromTrashedCopy(
        of target: URL,
        log: RemovalLog,
        fileManager: FileManager = .default
    ) -> [String] {
        guard !fileManager.fileExists(atPath: target.path) else { return [] }
        let location = PathIdentity.location(target)
        let latest = log.history()
            .flatMap(\.records)
            .filter { PathIdentity.location(URL(fileURLWithPath: $0.path)) == location }
            .max { $0.timestamp < $1.timestamp }
        guard let trashed = latest?.trashedURL,
              fileManager.fileExists(atPath: trashed.appendingPathComponent("Contents/Info.plist").path)
        else { return [] }
        return ApplicationBundleReader.read(trashed, readsSignature: false).identifiers
    }
}
