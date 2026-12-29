import Foundation

public struct ApplicationRecord: Sendable, Equatable {
    public let url: URL
    public let name: String
    public let signature: ApplicationSignature
    public let provenance: DownloadProvenance
    public let firstSeen: Date?

    public init(
        url: URL,
        name: String,
        signature: ApplicationSignature,
        provenance: DownloadProvenance,
        firstSeen: Date?
    ) {
        self.url = url
        self.name = name
        self.signature = signature
        self.provenance = provenance
        self.firstSeen = firstSeen
    }
}

public enum ApplicationFinding: Sendable, Equatable {
    case unsigned
    case anonymous
    case signatureBroken(status: Int32)
    case contentsAltered(status: Int32)
    case contentsMissing(status: Int32)
    case notarisationRevoked
    case notarisationAbsent
    case unreadable
    case none

    public var isUnvouched: Bool {
        switch self {
        case .unsigned, .anonymous, .signatureBroken, .contentsAltered,
             .contentsMissing, .unreadable:
            return true
        case .notarisationRevoked, .notarisationAbsent, .none: return false
        }
    }

    public static func of(_ record: ApplicationRecord) -> ApplicationFinding {
        switch record.signature.signature {
        case .unsigned: return .unsigned
        case .adHoc: return .anonymous
        case .broken(let status): return .signatureBroken(status: status)
        case .unreadable, .missing: return .unreadable
        case .script: return .unsigned
        case .gated: return .none
        case .apple, .identified: break
        }
        if let status = record.signature.sealStatus {
            return status == SecurityCatalogue.missingContentStatus
                ? .contentsMissing(status: status)
                : .contentsAltered(status: status)
        }
        switch record.signature.notarisation {
        case .revoked: return .notarisationRevoked
        case .absent: return .notarisationAbsent
        case .unconfirmed(let status): return .signatureBroken(status: status)
        case .notarised, .notApplicable: return .none
        }
    }
}

public struct ApplicationInventory: Sendable {
    public struct DirectoryFailure: Sendable, Equatable {
        public let url: URL
        public let errnoValue: Int32?

        public init(url: URL, errnoValue: Int32?) {
            self.url = url
            self.errnoValue = errnoValue
        }
    }

    public struct Result: Sendable {
        public let records: [ApplicationRecord]
        public let failures: [DirectoryFailure]

        public init(records: [ApplicationRecord], failures: [DirectoryFailure]) {
            self.records = records
            self.failures = failures
        }
    }

    private let directories: [URL]
    private let signatureOf: @Sendable (URL, Bool) -> ApplicationSignature
    private let provenanceOf: @Sendable (URL) -> DownloadProvenance

    public init(
        directories: [URL],
        signatureOf: @escaping @Sendable (URL, Bool) -> ApplicationSignature
            = ApplicationSignatureProbe.read,
        provenanceOf: @escaping @Sendable (URL) -> DownloadProvenance = ProvenanceReader.read
    ) {
        self.directories = directories
        self.signatureOf = signatureOf
        self.provenanceOf = provenanceOf
    }

    public func scan(reporting: (URL) -> Void = { _ in }) -> Result {
        var urls: [URL] = []
        var failures: [DirectoryFailure] = []
        var seen: Set<String> = []

        for directory in directories {
            for url in bundles(in: directory, depth: 0, failures: &failures) {
                guard seen.insert(PathIdentity.canonical(url)).inserted else { continue }
                reporting(url)
                urls.append(url)
            }
        }
        return Result(records: records(for: urls), failures: failures)
    }

    private func records(for urls: [URL]) -> [ApplicationRecord] {
        guard urls.count > 1 else { return urls.map(record(for:)) }
        let collector = RecordCollector(count: urls.count)
        DispatchQueue.concurrentPerform(iterations: urls.count) { index in
            collector.put(record(for: urls[index]), at: index)
        }
        return collector.inOrder()
    }

    private func record(for url: URL) -> ApplicationRecord {
        let provenance = provenanceOf(url)
        return ApplicationRecord(
            url: url,
            name: url.deletingPathExtension().lastPathComponent,
            signature: signatureOf(url, provenance.isFromAppStore),
            provenance: provenance,
            firstSeen: FileDates.creationDate(of: url)
        )
    }

    private func bundles(
        in directory: URL,
        depth: Int,
        failures: inout [DirectoryFailure]
    ) -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            failures.append(
                DirectoryFailure(url: directory, errnoValue: (error as NSError).posixCode)
            )
            return []
        }

        var found: [URL] = []
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if url.pathExtension == "app" {
                found.append(url)
                continue
            }
            guard depth < SecurityCatalogue.applicationDepth, isDirectory(url) else { continue }
            found.append(contentsOf: bundles(in: url, depth: depth + 1, failures: &failures))
        }
        return found
    }

    private func isDirectory(_ url: URL) -> Bool {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return false }
        return (status.st_mode & S_IFMT) == S_IFDIR
    }
}

private final class RecordCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [ApplicationRecord?]

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    func put(_ record: ApplicationRecord, at index: Int) {
        lock.lock()
        defer { lock.unlock() }
        slots[index] = record
    }

    func inOrder() -> [ApplicationRecord] {
        lock.lock()
        defer { lock.unlock() }
        return slots.compactMap { $0 }
    }
}
