import Foundation

public enum AttachedDiskImages {
    static let tool = URL(fileURLWithPath: "/usr/bin/hdiutil")

    @Sendable
    public static func paths() -> Set<String> {
        paths(using: CommandRunner())
    }

    static func paths(using runner: CommandRunning) -> Set<String> {
        guard let output = try? runner.run(executable: tool, arguments: ["info", "-plist"]),
              output.succeeded,
              let plist = try? PropertyListSerialization.propertyList(from: output.standardOutput, format: nil)
                as? [String: Any],
              let images = plist["images"] as? [[String: Any]]
        else {
            CleanerLog.measurement.error("hdiutil info could not be read")
            return []
        }
        return Set(images.compactMap { $0["image-path"] as? String }
            .map { PathIdentity.canonical(URL(fileURLWithPath: $0)) })
    }
}
