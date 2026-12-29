import Darwin
import Foundation

enum XcodeBuildFolder {
    static func lastUse(of folder: URL) -> Date? {
        let path = folder.path + "/info.plist"
        guard access(path, F_OK) == 0,
              let facts = NSDictionary(contentsOfFile: path),
              facts["WorkspacePath"] is String else { return nil }
        return facts["LastAccessedDate"] as? Date ?? .distantPast
    }
}
