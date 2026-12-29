import Foundation

public struct ScannedFile: Sendable, Equatable {
    public let url: URL
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let ownBytes: Int64

    public init(url: URL, logicalBytes: Int64, allocatedBytes: Int64, ownBytes: Int64? = nil) {
        self.url = url
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
        self.ownBytes = ownBytes ?? allocatedBytes
    }
}

public struct ScannedPackage: Sendable, Equatable {
    public let url: URL
    public let fileCount: Int
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
}

public struct FileInventoryResult: Sendable {
    public var candidates: [ScannedFile] = []
    public var sparse: [ScannedFile] = []
    public var packages: [ScannedPackage] = []
    public var filesInPackages = 0
    public var bytesInPackages: Int64 = 0
    public var symbolicLinks = 0
    /// Dataless files are counted, not offered: removing one frees nothing here and deletes it from iCloud.
    public var datalessFiles = 0
    public var hardLinkedNames = 0
    public var filesRead = 0
    public var directoriesRead = 0
    public var unreadable: [UnreadablePath] = []
    public var unreadableCount = 0
}

public struct FileInventory: Sendable {
    private let roots: [FileRoot]
    private let excluded: Set<String>
    private let thresholds: LargeFileThresholds
    private static let recordedFailureLimit = DeduplicatingSizer.recordedFailureLimit

    public init(roots: [FileRoot], excluded: [URL], thresholds: LargeFileThresholds) {
        self.roots = roots
        self.excluded = Set(excluded.map(PathIdentity.canonical))
        self.thresholds = thresholds
    }

    public func scan(reporting: (String, Int) -> Void) -> FileInventoryResult {
        var result = FileInventoryResult()
        var linkedIdentities: Set<LinkIdentity> = []
        for root in roots {
            walk(root, into: &result, identities: &linkedIdentities, reporting: reporting)
        }
        return result
    }

    private struct LinkIdentity: Hashable {
        let device: Int32
        let inode: UInt64
    }

    private func walk(
        _ root: FileRoot,
        into result: inout FileInventoryResult,
        identities: inout Set<LinkIdentity>,
        reporting: (String, Int) -> Void
    ) {
        guard let rootFacts = try? FileMeasurement.facts(of: root.url), rootFacts.isDirectory else {
            return
        }
        reporting(root.url.path, result.candidates.count)

        var enumerationFailures = 0
        var failedEntries: [UnreadablePath] = []
        let enumerator = FileManager.default.enumerator(
            at: root.url,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { failedURL, error in
                enumerationFailures += 1
                if failedEntries.count < Self.recordedFailureLimit {
                    failedEntries.append(
                        UnreadablePath(
                            url: failedURL,
                            root: root.url,
                            errnoValue: Self.posixCode(of: error)
                        )
                    )
                }
                return true
            }
        )
        guard let enumerator else {
            result.unreadableCount += 1
            result.unreadable.append(UnreadablePath(url: root.url, root: nil, errnoValue: nil))
            return
        }

        var openPackage: (prefix: String, index: Int)?

        // The pool sits inside the loop: every step returns an autoreleased URL.
        while true {
            let exhausted = autoreleasepool { () -> Bool in
                guard let url = enumerator.nextObject() as? URL else { return true }
                let path = url.path
                if let open = openPackage, !path.hasPrefix(open.prefix) { openPackage = nil }

                guard let facts = try? FileMeasurement.facts(of: url) else {
                    result.unreadableCount += 1
                    if result.unreadable.count < Self.recordedFailureLimit {
                        result.unreadable.append(
                            UnreadablePath(url: url, root: root.url, errnoValue: nil)
                        )
                    }
                    return false
                }

                if facts.isSymbolicLink {
                    result.symbolicLinks += 1
                    return false
                }

                if facts.isDirectory {
                    directory(
                        url: url,
                        path: path,
                        root: root,
                        enumerator: enumerator,
                        openPackage: &openPackage,
                        result: &result,
                        reporting: reporting
                    )
                    return false
                }

                guard facts.isRegularFile else { return false }
                file(url: url, facts: facts, openPackage: openPackage, result: &result, identities: &identities)
                return false
            }
            if exhausted { break }
        }

        result.unreadableCount += enumerationFailures
        for entry in failedEntries where result.unreadable.count < Self.recordedFailureLimit {
            result.unreadable.append(entry)
        }
    }

    private func directory(
        url: URL,
        path: String,
        root: FileRoot,
        enumerator: FileManager.DirectoryEnumerator,
        openPackage: inout (prefix: String, index: Int)?,
        result: inout FileInventoryResult,
        reporting: (String, Int) -> Void
    ) {
        guard PrivacyGate.mayDescend(to: url, fromRoot: root.url) else {
            enumerator.skipDescendants()
            return
        }
        let isLeftOut = openPackage == nil && LargeFileCatalogue.isToolFolder(url)
        guard !isLeftOut, !excluded.contains(PathIdentity.canonical(url)) else {
            enumerator.skipDescendants()
            return
        }

        result.directoriesRead += 1
        if openPackage == nil && FilePackage.isPackage(url) {
            openPackage = (prefix: path + "/", index: result.packages.count)
            result.packages.append(
                ScannedPackage(url: url, fileCount: 0, logicalBytes: 0, allocatedBytes: 0)
            )
            reporting(path, result.candidates.count)
            return
        }
        if result.directoriesRead % 512 == 0 { reporting(path, result.candidates.count) }
    }

    private func file(
        url: URL,
        facts: FileFacts,
        openPackage: (prefix: String, index: Int)?,
        result: inout FileInventoryResult,
        identities: inout Set<LinkIdentity>
    ) {
        // Checked before any read: opening a dataless file starts a download.
        guard !facts.isDataless else {
            result.datalessFiles += 1
            return
        }

        if facts.linkCount > 1 {
            let identity = LinkIdentity(device: facts.device, inode: facts.inode)
            guard identities.insert(identity).inserted else {
                result.hardLinkedNames += 1
                return
            }
        }

        result.filesRead += 1

        if let open = openPackage {
            var package = result.packages[open.index]
            package = ScannedPackage(
                url: package.url,
                fileCount: package.fileCount + 1,
                logicalBytes: package.logicalBytes + facts.logicalBytes,
                allocatedBytes: package.allocatedBytes + facts.allocatedBytes
            )
            result.packages[open.index] = package
            result.filesInPackages += 1
            result.bytesInPackages += facts.allocatedBytes
            return
        }

        guard facts.logicalBytes >= thresholds.minimumBytes else { return }
        let scanned = ScannedFile(
            url: url,
            logicalBytes: facts.logicalBytes,
            allocatedBytes: facts.allocatedBytes,
            ownBytes: Self.ownBytes(of: url, facts: facts)
        )
        if facts.isSparse {
            result.sparse.append(scanned)
        } else {
            result.candidates.append(scanned)
        }
    }

    private static func ownBytes(of url: URL, facts: FileFacts) -> Int64 {
        guard facts.linkCount <= 1 else { return 0 }
        guard case .identified(let clone) = CloneIdentity.read(url: url), clone.referenceCount > 1 else {
            return facts.allocatedBytes
        }
        return clone.privateBytes
    }

    private static func posixCode(of error: Error) -> Int32? {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return nil }
        return Int32(underlying.code)
    }
}
