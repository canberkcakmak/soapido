import Foundation

public enum MountedVolumes {
    public typealias Volume = (url: URL, name: String?, isReadOnly: Bool)

    public static func listed() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsReadOnlyKey]
        return mountedURLs(includingKeys: keys).map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url: url, name: values?.volumeName, isReadOnly: values?.volumeIsReadOnly ?? false)
        }
    }

    public static func listedURLs() -> [URL] { listed().map(\.url) }

    static func mountedURLs(includingKeys keys: [URLResourceKey]) -> [URL] {
        FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) ?? []
    }
}
