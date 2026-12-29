import Foundation

enum DiskMapAdmission {
    static func mayEnter(
        _ url: URL,
        fromRoot root: URL,
        home: URL,
        entersProtectedFolders: Bool
    ) -> Bool {
        if PrivacyGate.mayDescend(to: url, fromRoot: root) { return true }
        return entersProtectedFolders && ProtectedFolders.contains(url, inHome: home)
    }
}
