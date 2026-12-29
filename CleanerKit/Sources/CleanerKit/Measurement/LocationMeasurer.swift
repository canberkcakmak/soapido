import Foundation

struct LocationMeasurer {
    private struct MeasuredSection {
        let start: DeduplicatingSizer.Mark
        let end: DeduplicatingSizer.Mark
    }

    private(set) var sizer = DeduplicatingSizer()
    private(set) var unreadablePaths: [UnreadablePath] = []
    private(set) var unreadableFileCount = 0
    private var measuredSections: [String: MeasuredSection] = [:]
    private var joinedSizers: [DeduplicatingSizer] = []

    mutating func join(_ other: LocationMeasurer) {
        unreadablePaths += other.unreadablePaths
        unreadableFileCount += other.unreadableFileCount
        joinedSizers += [other.sizer] + other.joinedSizers
    }

    private func total<Figure: AdditiveArithmetic>(_ figure: (DeduplicatingSizer) -> Figure) -> Figure {
        joinedSizers.reduce(figure(sizer)) { $0 + figure($1) }
    }

    mutating func item(for location: CleanupLocation) -> CleanupItem? {
        let exists = location.url.map { FileManager.default.fileExists(atPath: $0.path) } ?? true
        guard exists || location.showsWhenMissing else { return nil }

        var logicalBytes: Int64 = 0
        var reclaimableBytes: Int64?
        var isPartial = false

        switch location.sizing {
        case .measured:
            let roots = location.removalPaths.isEmpty
                ? [location.url].compactMap { $0 }
                : location.removalPaths
            guard !roots.isEmpty, exists else { break }
            sizer.beginSection()
            let start = sizer.mark
            for root in roots { sizer.addRecursively(url: root) }
            let section = sizer.section(since: start)
            logicalBytes = section.logicalBytes
            reclaimableBytes = section.allocatedBytes
            isPartial = section.hasUnreadableFiles
            unreadableFileCount += section.unreadableFiles
            for entry in sizer.unreadableEntries(since: start) {
                unreadablePaths.append(
                    UnreadablePath(url: entry.url, root: location.url, errnoValue: entry.errnoValue)
                )
            }
            measuredSections[location.id] = MeasuredSection(start: start, end: sizer.mark)
        case .reported(let logical, let reclaimable):
            logicalBytes = logical ?? 0
            reclaimableBytes = reclaimable
        case .notSized:
            reclaimableBytes = nil
        }

        return CleanupItem(
            id: location.id,
            groupID: location.groupID,
            title: location.title,
            path: location.url,
            dimension: .disk,
            logicalBytes: logicalBytes,
            reclaimableBytes: reclaimableBytes,
            evidence: location.evidence,
            risk: location.risk,
            method: location.method,
            reversibility: location.reversibility,
            warning: location.warning,
            preconditions: location.preconditions,
            removalPaths: location.removalPaths,
            isPartialMeasurement: isPartial,
            // Read during the scan: the path may be gone by removal time.
            volumeURL: Self.volume(of: location),
            lastUsedAt: location.lastUsedAt
        )
    }

    private static func volume(of location: CleanupLocation) -> URL? {
        guard let source = location.url ?? location.removalPaths.first else { return nil }
        return VolumeCapacity.volumeURL(for: source)
    }

    mutating func recordUnreadable(root url: URL, errnoValue: Int32?) {
        unreadablePaths.append(UnreadablePath(url: url, root: nil, errnoValue: errnoValue))
        unreadableFileCount += 1
    }

    func correctingSharedBytes(in items: [CleanupItem]) -> [CleanupItem] {
        guard sizer.hasUnfreeableBytes else { return items }
        return items.map { item in
            guard let section = measuredSections[item.id],
                  let reclaimable = item.reclaimableBytes else { return item }
            let unfreeable = sizer.unfreeableBytes(between: section.start, and: section.end)
            guard unfreeable > 0 else { return item }
            return item.withReclaimableBytes(max(0, reclaimable - unfreeable))
        }
    }

    func withoutEmptyFolders(_ items: [CleanupItem]) -> [CleanupItem] {
        items.filter { item in
            guard let section = measuredSections[item.id] else { return true }
            return section.start.entriesMet < section.end.entriesMet || item.isPartialMeasurement
        }
    }

    func externalLinkNote(id: String, groupID: String) -> CleanupItem? {
        note(
            id: id,
            groupID: groupID,
            bytes: total(\.externallyLinkedBytes),
            title: L("measurement.external_links.title", total(\.externallyLinkedFiles)),
            reason: L("measurement.external_links.reason"),
            warning: { L("measurement.external_links.warning", $0) }
        )
    }

    func sharedCloneNote(id: String, groupID: String) -> CleanupItem? {
        note(
            id: id,
            groupID: groupID,
            bytes: total(\.sharedCloneBytes),
            title: L("measurement.shared_clones.title", total(\.sharedCloneFiles)),
            reason: L("measurement.shared_clones.reason"),
            warning: { L("measurement.shared_clones.warning", $0) }
        )
    }

    func sharedBetweenRowsNote(id: String, groupID: String) -> CleanupItem? {
        note(
            id: id,
            groupID: groupID,
            bytes: total(\.sharedBetweenRowsBytes),
            title: L("measurement.shared_rows.title", total(\.sharedBetweenRowsFiles)),
            reason: L("measurement.shared_rows.reason"),
            warning: { L("measurement.shared_rows.warning", $0) }
        )
    }

    private func note(
        id: String,
        groupID: String,
        bytes: Int64,
        title: String,
        reason: String,
        warning: (String) -> String
    ) -> CleanupItem? {
        guard bytes > 0 else { return nil }
        let formatted = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return CleanupItem(
            id: id,
            groupID: groupID,
            title: title,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .full,
            warning: warning(formatted),
            preconditions: []
        )
    }
}
