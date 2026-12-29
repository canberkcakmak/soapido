import Foundation

public enum RemovalError: Error {
    case unsupportedMethod(RemovalMethod)
    case recordNotWritten(record: RemovalRecord, underlying: Error)
}

extension RemovalError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedMethod:
            return L("error.removal.unsupported")
        case .recordNotWritten(let record, _):
            return L("error.removal.log_failed", record.path)
        }
    }
}

public enum Remover {
    public static func remove(
        url: URL,
        method: RemovalMethod,
        evidence: EvidenceLevel,
        log: RemovalLog = .default,
        finder: FinderTrash = FinderTrash()
    ) throws -> RemovalRecord {
        _ = try FileMeasurement.facts(of: url)
        let size = measure(url: url)
        if size.unreadableFiles > 0 {
            CleanerLog.removal.error(
                "measured \(size.unreadableFiles) unreadable entries under \(url.path, privacy: .private); recorded size is a lower bound"
            )
        }

        let record: RemovalRecord
        switch method {
        case .trash, .finderTrash:
            let trashedURL: URL?
            if method == .finderTrash {
                trashedURL = try finder.move(url)
            } else {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                trashedURL = resulting as URL?
            }
            // The item was trashed even when macOS returns no location, so this gets its own method name.
            record = RemovalRecord(
                path: url.path,
                logicalBytes: size.logicalBytes,
                allocatedBytes: size.allocatedBytes,
                unreadableFiles: size.unreadableFiles,
                cloneStatusUnknownFiles: size.cloneStatusUnknownFiles,
                evidence: evidence,
                method: trashedURL == nil ? "trash-location-unknown" : "trash",
                trashedURL: trashedURL,
                timestamp: Date()
            )

        case .permanent:
            try FileManager.default.removeItem(at: url)
            record = RemovalRecord(
                path: url.path,
                logicalBytes: size.logicalBytes,
                allocatedBytes: size.allocatedBytes,
                unreadableFiles: size.unreadableFiles,
                cloneStatusUnknownFiles: size.cloneStatusUnknownFiles,
                evidence: evidence,
                method: "permanent",
                trashedURL: nil,
                timestamp: Date()
            )

        case .command, .docker, .calls, .signal, .startupSwitch, .notRemovable:
            throw RemovalError.unsupportedMethod(method)
        }

        do {
            try log.append(record)
        } catch {
            CleanerLog.removal.error(
                "removal record not written for \(record.path, privacy: .private): \(error.localizedDescription, privacy: .private)"
            )
            throw RemovalError.recordNotWritten(record: record, underlying: error)
        }
        return record
    }

    /// A directory's own inode carries no bytes, so the tree is summed through the sizer.
    private static func measure(url: URL) -> TreeMeasurement {
        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: url)
        return TreeMeasurement(
            logicalBytes: sizer.totalLogicalBytes,
            allocatedBytes: sizer.reclaimableAllocatedBytes,
            unreadableFiles: sizer.unreadableFiles,
            cloneStatusUnknownFiles: sizer.cloneStatusUnknownFiles
        )
    }

    private struct TreeMeasurement {
        let logicalBytes: Int64
        let allocatedBytes: Int64
        let unreadableFiles: Int
        let cloneStatusUnknownFiles: Int
    }
}
