import Foundation

/// Sums the bytes that would actually be freed, not the bytes the file system reports.
public struct DeduplicatingSizer: Sendable {
    private struct IdentityKey: Hashable {
        let device: Int32
        let inode: UInt64
    }

    public struct UnreadableEntry: Sendable, Equatable {
        public let url: URL
        public let errnoValue: Int32?

        public init(url: URL, errnoValue: Int32?) {
            self.url = url
            self.errnoValue = errnoValue
        }
    }

    private struct CountedInode {
        let allocated: Int64
        let linkCount: UInt16
        let sequence: Int
        let section: Int
        let cloneID: UInt64?
        var pathHashes: Set<UInt64>
        var otherSections: Set<Int> = []
    }

    private struct CloneFamily {
        let referenceCount: UInt32
        var memberCount: Int
        var privateBytes: Int64
        var countedMember: IdentityKey?
    }

    private var openSection = 0
    private var sectionsBegun = 0

    private var seenIdentities: Set<IdentityKey> = []
    private var seenCloneIDs: Set<UInt64> = []
    private var countedInodes: [IdentityKey: CountedInode] = [:]
    private var cloneFamilies: [UInt64: CloneFamily] = [:]

    public private(set) var totalAllocatedBytes: Int64 = 0
    public private(set) var totalLogicalBytes: Int64 = 0
    public private(set) var countedFiles: Int = 0
    public private(set) var countedDirectories: Int = 0
    private(set) var datalessFiles: Int = 0
    private(set) var duplicateIdentityFiles: Int = 0
    private(set) var duplicateCloneFiles: Int = 0
    private(set) var sparseFiles: Int = 0
    private(set) var sparseAllocatedBytes: Int64 = 0
    public private(set) var unreadableFiles: Int = 0
    public private(set) var skippedProtectedPaths: Int = 0
    public private(set) var unreadableEntries: [UnreadableEntry] = []
    public static let recordedFailureLimit = 500
    public private(set) var cloneStatusUnknownFiles: Int = 0

    private var entriesMet = 0

    public init() {}

    public mutating func beginSection() {
        sectionsBegun += 1
        openSection = sectionsBegun
    }

    public mutating func add(url: URL) {
        autoreleasepool {
            guard let facts = measuredFacts(of: url) else { return }
            add(facts: facts, url: url)
        }
    }

    public mutating func addRecursively(url: URL) {
        autoreleasepool { addRecursivelyInsideAPool(url: url) }
    }

    private mutating func addRecursivelyInsideAPool(url: URL) {
        guard let facts = measuredFacts(of: url) else { return }
        add(facts: facts, url: url)
        guard facts.isDirectory else { return }

        var enumerationFailures = 0
        var failedEntries: [UnreadableEntry] = []
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { failedURL, error in
                CleanerLog.measurement.error(
                    "directory enumeration failed at \(failedURL.path, privacy: .private): \(error.localizedDescription, privacy: .private)"
                )
                enumerationFailures += 1
                if failedEntries.count < Self.recordedFailureLimit {
                    failedEntries.append(
                        UnreadableEntry(url: failedURL, errnoValue: Self.posixCode(of: error))
                    )
                }
                return true
            }
        )
        guard let enumerator else {
            record(UnreadableEntry(url: url, errnoValue: nil))
            return
        }

        // The pool sits inside the loop: every step returns an autoreleased URL.
        while true {
            if Task.isCancelled { break }
            let exhausted = autoreleasepool { () -> Bool in
                guard let child = enumerator.nextObject() as? URL else { return true }
                guard let childFacts = measuredFacts(of: child) else { return false }
                if childFacts.isDirectory || childFacts.isSymbolicLink,
                   !PrivacyGate.mayDescend(to: child, fromRoot: url) {
                    skippedProtectedPaths += 1
                    entriesMet += 1
                    if childFacts.isDirectory { enumerator.skipDescendants() }
                    return false
                }
                add(facts: childFacts, url: child)
                return false
            }
            if exhausted { break }
        }
        unreadableFiles += enumerationFailures
        for entry in failedEntries { appendRecorded(entry) }
    }

    private mutating func measuredFacts(of url: URL) -> FileFacts? {
        do {
            return try FileMeasurement.facts(of: url)
        } catch {
            CleanerLog.measurement.error("measurement failed: \(error.localizedDescription, privacy: .private)")
            record(UnreadableEntry(url: url, errnoValue: Self.posixCode(of: error)))
            return nil
        }
    }

    private mutating func record(_ entry: UnreadableEntry) {
        unreadableFiles += 1
        appendRecorded(entry)
    }

    private mutating func appendRecorded(_ entry: UnreadableEntry) {
        guard unreadableEntries.count < Self.recordedFailureLimit else { return }
        unreadableEntries.append(entry)
    }

    private static func posixCode(of error: Error) -> Int32? {
        if let measurement = error as? FileMeasurementError,
           case .statFailed(_, let code) = measurement {
            return code
        }
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return nil }
        return Int32(underlying.code)
    }

    private mutating func add(facts: FileFacts, url: URL) {
        if !facts.isDirectory { entriesMet += 1 }
        if facts.isDataless {
            datalessFiles += 1
            return
        }

        // One inode reached by two paths (firmlinks, overlapping roots) has linkCount 1 and still counts
        // once.
        let identity = IdentityKey(device: facts.device, inode: facts.inode)
        guard seenIdentities.insert(identity).inserted else {
            duplicateIdentityFiles += 1
            noteSecondPath(to: identity, at: url)
            return
        }

        guard !facts.isDirectory else {
            countedDirectories += 1
            return
        }

        // A file with no allocated blocks cannot contribute bytes, so its clone identity cannot
        // change the result.
        var cloneID: UInt64?
        if facts.allocatedBytes > 0 {
            switch CloneIdentity.read(url: url) {
            case .unknown:
                cloneStatusUnknownFiles += 1
            case .identified(let clone) where clone.referenceCount > 1:
                cloneID = clone.id
                register(of: clone)
                guard seenCloneIDs.insert(clone.id).inserted else {
                    duplicateCloneFiles += 1
                    noteSecondMember(ofCloneFamily: clone.id)
                    return
                }
            case .identified:
                break
            }
        }

        let sequence = countedFiles
        totalAllocatedBytes += facts.allocatedBytes
        totalLogicalBytes += facts.logicalBytes
        countedFiles += 1
        // Registered only once counted: a skipped clone never entered the total.
        if facts.linkCount > 1 || cloneID != nil {
            countedInodes[identity] = CountedInode(
                allocated: facts.allocatedBytes,
                linkCount: facts.linkCount,
                sequence: sequence,
                section: openSection,
                cloneID: cloneID,
                pathHashes: facts.linkCount > 1 ? [Self.canonicalPathHash(of: url)] : []
            )
        }
        if let cloneID { cloneFamilies[cloneID]?.countedMember = identity }
        if facts.isSparse {
            sparseFiles += 1
            sparseAllocatedBytes += facts.allocatedBytes
        }
    }

    /// Skipped members are registered too: a clone family is complete only when all its references were seen.
    private mutating func register(of clone: CloneIdentity) {
        var family = cloneFamilies[clone.id]
            ?? CloneFamily(referenceCount: clone.referenceCount, memberCount: 0, privateBytes: 0)
        family.memberCount += 1
        family.privateBytes += clone.privateBytes
        cloneFamilies[clone.id] = family
    }

    private mutating func noteSecondPath(to identity: IdentityKey, at url: URL) {
        guard var inode = countedInodes[identity], inode.linkCount > 1 else { return }
        let isNewPath = inode.pathHashes.insert(Self.canonicalPathHash(of: url)).inserted
        if isNewPath, inode.section != openSection {
            inode.otherSections.insert(openSection)
        }
        countedInodes[identity] = inode
    }

    private mutating func noteSecondMember(ofCloneFamily cloneID: UInt64) {
        guard let counted = cloneFamilies[cloneID]?.countedMember,
              var inode = countedInodes[counted], inode.section != openSection else { return }
        inode.otherSections.insert(openSection)
        countedInodes[counted] = inode
    }

    private static func canonicalPathHash(of url: URL) -> UInt64 {
        var hasher = Hasher()
        hasher.combine(url.resolvingSymlinksInPath().standardized.path)
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    public struct Mark: Sendable, Equatable {
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let files: Int
        public let unreadableFiles: Int
        public let recordedFailures: Int
        public let entriesMet: Int
    }

    public struct Section: Sendable, Equatable {
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let files: Int
        public let unreadableFiles: Int

        public var hasUnreadableFiles: Bool { unreadableFiles > 0 }
    }

    public var mark: Mark {
        Mark(
            allocatedBytes: totalAllocatedBytes,
            logicalBytes: totalLogicalBytes,
            files: countedFiles,
            unreadableFiles: unreadableFiles,
            recordedFailures: unreadableEntries.count,
            entriesMet: entriesMet
        )
    }

    public func section(since start: Mark) -> Section {
        Section(
            allocatedBytes: totalAllocatedBytes - start.allocatedBytes,
            logicalBytes: totalLogicalBytes - start.logicalBytes,
            files: countedFiles - start.files,
            unreadableFiles: unreadableFiles - start.unreadableFiles
        )
    }

    public func unreadableEntries(since start: Mark) -> [UnreadableEntry] {
        guard start.recordedFailures < unreadableEntries.count else { return [] }
        return Array(unreadableEntries[start.recordedFailures...])
    }

    private func isExternallyLinked(_ inode: CountedInode) -> Bool {
        inode.linkCount > 1 && inode.pathHashes.count < Int(inode.linkCount)
    }

    /// A clone sibling outside the scan keeps the shared blocks alive.
    private func splitFamily(of inode: CountedInode) -> CloneFamily? {
        guard let cloneID = inode.cloneID, let family = cloneFamilies[cloneID],
              family.memberCount < Int(family.referenceCount) else { return nil }
        return family
    }

    /// Computed on demand: a later `add` can bring the outside link into the scanned set.
    public var externallyLinkedBytes: Int64 {
        countedInodes.values.reduce(0) { total, inode in
            isExternallyLinked(inode) ? total + inode.allocated : total
        }
    }

    public var externallyLinkedFiles: Int {
        countedInodes.values.count(where: isExternallyLinked)
    }

    public var sharedCloneBytes: Int64 {
        countedInodes.values.reduce(0) { total, inode in
            total + sharedCloneBytes(of: inode)
        }
    }

    public var sharedCloneFiles: Int {
        countedInodes.values.count { sharedCloneBytes(of: $0) > 0 }
    }

    private func sharedCloneBytes(of inode: CountedInode) -> Int64 {
        guard !isExternallyLinked(inode), let family = splitFamily(of: inode) else { return 0 }
        return inode.allocated - min(inode.allocated, family.privateBytes)
    }

    public var sharedBetweenRowsBytes: Int64 {
        countedInodes.values.reduce(0) { $0 + sharedBetweenRowsBytes(of: $1) }
    }

    public var sharedBetweenRowsFiles: Int {
        countedInodes.values.count { sharedBetweenRowsBytes(of: $0) > 0 }
    }

    private func sharedBetweenRowsBytes(of inode: CountedInode) -> Int64 {
        guard !inode.otherSections.isEmpty else { return 0 }
        return max(0, inode.allocated - unfreeableOutsideTheScan(of: inode))
    }

    private func unfreeableOutsideTheScan(of inode: CountedInode) -> Int64 {
        isExternallyLinked(inode) ? inode.allocated : sharedCloneBytes(of: inode)
    }

    private func unfreeableFromOneRow(of inode: CountedInode) -> Int64 {
        unfreeableOutsideTheScan(of: inode) + sharedBetweenRowsBytes(of: inode)
    }

    public var hasUnfreeableBytes: Bool {
        countedInodes.values.contains { unfreeableFromOneRow(of: $0) > 0 }
    }

    public func unfreeableBytes(between start: Mark, and end: Mark) -> Int64 {
        countedInodes.values.reduce(0) { total, inode in
            guard inode.sequence >= start.files, inode.sequence < end.files else { return total }
            return total + unfreeableFromOneRow(of: inode)
        }
    }

    public var reclaimableAllocatedBytes: Int64 {
        totalAllocatedBytes
            - countedInodes.values.reduce(0) { $0 + unfreeableOutsideTheScan(of: $1) }
    }
}

public enum CloneLookup: Sendable {
    case identified(CloneIdentity)
    case unknown
}

public struct CloneIdentity: Sendable, Equatable {
    public let id: UInt64
    public let referenceCount: UInt32
    public let privateBytes: Int64

    public init(id: UInt64, referenceCount: UInt32, privateBytes: Int64) {
        self.id = id
        self.referenceCount = referenceCount
        self.privateBytes = privateBytes
    }

    public static func read(url: URL) -> CloneLookup {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(
            ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_CLONE_REFCNT
        )

        var buffer = [UInt8](repeating: 0, count: 256)
        // FSOPT_NOFOLLOW: a symlink must report its own clone status, not its target's.
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            getattrlist(url.path, &list, raw.baseAddress, raw.count, options) == 0
        }
        guard ok else { return .unknown }

        return buffer.withUnsafeBytes { raw -> CloneLookup in
            guard raw.count >= 4 else { return .unknown }
            // Layout: u_int32_t length, then PRIVATESIZE, CLONEID and CLONE_REFCNT, packed without padding.
            let reportedLength = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self))
            guard reportedLength >= 4 + 8 + 8 + 4, raw.count >= reportedLength else { return .unknown }
            let privateBytes = raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
            let cloneID = raw.loadUnaligned(fromByteOffset: 12, as: UInt64.self)
            let refCount = raw.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
            return .identified(
                CloneIdentity(
                    id: cloneID,
                    referenceCount: refCount,
                    privateBytes: max(0, privateBytes)
                )
            )
        }
    }
}
