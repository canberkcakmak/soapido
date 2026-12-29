import Foundation

public enum FilePackage {
    /// Lower-cased, because the file system compares extensions case-insensitively.
    private static let extensions: Set<String> = [
        "app", "framework", "dsym", "xcframework", "appex", "bundle", "kext",
        "plugin", "xpc", "systemextension", "qlgenerator", "prefpane",
        "mdimporter", "component",
        "xcarchive", "xcresult",
        "photoslibrary", "musiclibrary", "tvlibrary", "aplibrary",
        "fcpbundle", "imovielibrary", "theater", "logicx", "band",
        "sparsebundle",
        "rtfd", "scptd", "pages", "numbers", "key",
    ]

    public static func isPackage(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}

public enum ContentAddressedStore: String, Sendable, CaseIterable {
    case git = ".git"
    case nodeModules = "node_modules"
    case pubCache = ".pub-cache"

    public static func owning(_ url: URL) -> ContentAddressedStore? {
        let components = Set(url.pathComponents)
        return allCases.first { components.contains($0.rawValue) }
    }

    public var label: String {
        switch self {
        case .git: return L("large.store.git")
        case .nodeModules: return L("large.store.node_modules")
        case .pubCache: return L("large.store.pub_cache")
        }
    }
}
