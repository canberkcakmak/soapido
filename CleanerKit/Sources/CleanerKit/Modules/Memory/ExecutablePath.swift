import Foundation

public enum ExecutablePath {
    private static let systemPrefixes = ["/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/sbin/", "/Library/Apple/"]
    private static let bundleSuffixes = [".app/", ".systemextension/", ".appex/"]
    static let androidEmulatorFolder = "/emulator/qemu/"

    public static func isSystem(_ path: String) -> Bool {
        systemPrefixes.contains { path.hasPrefix($0) }
    }

    public static func isAndroidEmulator(_ path: String) -> Bool {
        path.contains(androidEmulatorFolder)
    }

    public static func isBundleMain(_ path: String) -> Bool {
        path.range(of: #"\.(app|appex|xpc)/Contents/MacOS/[^/]+$"#, options: .regularExpression) != nil
    }

    public static func isInsideApplication(_ path: String) -> Bool {
        path.contains(".app/Contents/") && !path.contains(".framework/")
    }

    public static func outermostApplication(_ path: String) -> String? {
        guard let range = path.range(of: ".app/"),
              !path[..<range.lowerBound].contains(".framework/")
        else { return nil }
        return String(path[..<range.upperBound].dropLast())
    }

    public static func isSystemService(_ path: String) -> Bool {
        isSystem(path) && path.contains(".xpc/Contents/MacOS/")
    }

    public static func outermostBundle(_ path: String) -> String? {
        let ranges = bundleSuffixes.compactMap { path.range(of: $0) }
        guard let first = ranges.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        return String(path[..<first.upperBound].dropLast())
    }
}
