import Darwin
import Foundation

public struct FolderWeights: Sendable, Equatable {
    public let bytes: [String: Int64]
    public let totalBytes: Int64
    public let unreadableCount: Int
    public let entryCount: Int
}

/// Weighs the whole disk folder by folder.
public struct FolderWeighing: Sendable {
    public static let defaultFloor: Int64 = 100_000_000
    public static let dataVolume = "/System/Volumes/Data"

    private let root: String
    /// Dropped from every path, so folders are named as Finder names them.
    private let hiddenPrefix: String
    private let floor: Int64
    private let skips: @Sendable (String) -> Bool

    public init(
        root: String = FolderWeighing.dataVolume,
        hiddenPrefix: String = FolderWeighing.dataVolume,
        floor: Int64 = FolderWeighing.defaultFloor,
        skipping skips: @escaping @Sendable (String) -> Bool = { _ in false }
    ) {
        self.root = root
        self.hiddenPrefix = hiddenPrefix
        self.floor = floor
        self.skips = skips
    }

    private struct Folder {
        let parent: Int
        let name: String
        var bytes: Int64 = 0
    }

    /// One set of blocks can be reached through several names.
    private struct SharedBlocks {
        var inode: UInt64
        var folder: Int
        var bytes: Int64
    }

    /// Nil when stopped: comparing a partial weighing with a whole one would report deletions.
    public func run(isCancelled: () -> Bool = { false }) -> FolderWeights? {
        let policy = getiopolicy_np(Self.datalessPolicy, IOPOL_SCOPE_THREAD)
        setiopolicy_np(Self.datalessPolicy, IOPOL_SCOPE_THREAD, Self.neverDownload)
        defer { setiopolicy_np(Self.datalessPolicy, IOPOL_SCOPE_THREAD, max(policy, 0)) }

        let reader = BulkDirectoryReader()
        var folders = [Folder(parent: -1, name: root)]
        var pending = [(index: 0, path: root)]
        var largeFiles: [(folder: Int, name: String, bytes: Int64)] = []
        var clones: [UInt64: SharedBlocks] = [:]
        var linkedInodes: Set<UInt64> = []
        var unreadable = 0
        var entries = 0

        while let (index, path) = pending.popLast() {
            if isCancelled() { return nil }
            let refusal = reader.read(path) { entry in
                entries += 1
                guard !entry.isDataless else { return }
                switch entry.kind {
                case .directory:
                    let child = path == "/" ? "/" + entry.name : path + "/" + entry.name
                    guard !entry.isMountPoint, !skips(shown(child)) else { return }
                    pending.append((folders.count, child))
                    folders.append(Folder(parent: index, name: entry.name))
                case .file, .other:
                    if entry.linkCount > 1, !linkedInodes.insert(entry.inode).inserted { return }
                    if let cloneID = entry.cloneID {
                        let known = clones[cloneID]
                        if known.map({ entry.inode < $0.inode }) ?? true {
                            clones[cloneID] = SharedBlocks(
                                inode: entry.inode, folder: index,
                                bytes: max(entry.allocatedBytes, known?.bytes ?? 0)
                            )
                        }
                        return
                    }
                    folders[index].bytes += entry.allocatedBytes
                    if entry.allocatedBytes >= floor {
                        largeFiles.append((index, entry.name, entry.allocatedBytes))
                    }
                }
            }
            if refusal != nil { unreadable += 1 }
        }

        for shared in clones.values { folders[shared.folder].bytes += shared.bytes }
        for index in folders.indices.dropFirst().reversed() {
            folders[folders[index].parent].bytes += folders[index].bytes
        }

        var weights: [String: Int64] = [:]
        for index in folders.indices where folders[index].bytes >= floor {
            weights[shown(path(of: index, in: folders))] = folders[index].bytes
        }
        for file in largeFiles {
            weights[shown(path(of: file.folder, in: folders) + "/" + file.name)] = file.bytes
        }
        return FolderWeights(
            bytes: weights, totalBytes: folders[0].bytes, unreadableCount: unreadable, entryCount: entries
        )
    }

    private func path(of index: Int, in folders: [Folder]) -> String {
        var names: [String] = []
        var current = index
        while current >= 0 {
            names.append(folders[current].name)
            current = folders[current].parent
        }
        return names.reversed().joined(separator: "/")
    }

    private func shown(_ path: String) -> String {
        guard path.hasPrefix(hiddenPrefix) else { return path }
        let rest = path.dropFirst(hiddenPrefix.count)
        return rest.isEmpty ? "/" : String(rest)
    }

    private static let datalessPolicy: Int32 = 3
    private static let neverDownload: Int32 = 1
}
