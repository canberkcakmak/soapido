import CleanerKit
import Foundation

enum DiskPlace {
    static func name(of path: String, home: String = NSHomeDirectory()) -> String {
        let place = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        switch place {
        case "/private/tmp", "/private/var/folders": return L("growth.place.temporary")
        case "~/Library/Caches", "/Library/Caches": return L("growth.place.caches")
        case "~/.Trash": return L("growth.place.trash")
        case "~/Library/Developer/Xcode/DerivedData": return "Xcode DerivedData"
        case "~/Library/Developer/CoreSimulator", "~/Library/Developer/CoreSimulator/Devices": return "iOS Simulator"
        case "~/.gradle", "~/.gradle/caches": return "Gradle"
        case "~/.claude", "~/.claude/projects": return "Claude Code"
        case "~/Library/Android/sdk", "~/Library/Android": return "Android SDK"
        case "~/Library/Containers/com.docker.docker": return "Docker"
        case "~": return L("map.root.home")
        case "/": return L("gauge.disk")
        default: return (path as NSString).lastPathComponent
        }
    }
}
