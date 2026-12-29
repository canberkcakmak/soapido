import Darwin
import Foundation

public enum ProgramWritability: String, Sendable, Equatable {
    case programFile
    case enclosingFolder
    case no
    case notChecked

    public var isWritable: Bool { self == .programFile || self == .enclosingFolder }

    public var label: String {
        switch self {
        case .programFile: return L("security.writable.file")
        case .enclosingFolder: return L("security.writable.folder")
        case .no: return L("security.writable.no")
        case .notChecked: return L("security.writable.not_checked")
        }
    }
}

public struct PersistenceRecord: Sendable, Equatable {
    public let item: StartupItem
    public let programPath: String?
    public let writability: ProgramWritability

    public init(item: StartupItem, programPath: String?, writability: ProgramWritability) {
        self.item = item
        self.programPath = programPath
        self.writability = writability
    }

    public var isReportable: Bool { item.signature.isUnvouched || writability.isWritable }

    public var runsAsRootFromAWritablePlace: Bool {
        item.job.domain.requiresAdministrator && writability.isWritable
    }
}

public struct AssessedPersistence: Sendable, Equatable {
    public let record: PersistenceRecord
    public let assessment: BehaviourAssessment

    public init(record: PersistenceRecord, assessment: BehaviourAssessment) {
        self.record = record
        self.assessment = assessment
    }
}

public struct PersistenceAudit: Sendable {
    public struct Result: Sendable {
        public let records: [PersistenceRecord]

        public init(records: [PersistenceRecord]) {
            self.records = records
        }

        public var reportable: [PersistenceRecord] { records.filter(\.isReportable) }
    }

    private let items: @Sendable (@escaping (URL) -> Void) -> [StartupItem]
    private let writabilityOf: @Sendable (String) -> ProgramWritability

    public init(
        items: @escaping @Sendable (@escaping (URL) -> Void) -> [StartupItem],
        writabilityOf: @escaping @Sendable (String) -> ProgramWritability = PersistenceAudit.writability
    ) {
        self.items = items
        self.writabilityOf = writabilityOf
    }

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        userID: uid_t = getuid()
    ) {
        let directories = StartupInventory.defaultDirectories(
            homeDirectory: homeDirectory,
            systemRoot: systemRoot
        )
        self.init(items: { reporting in
            let disabled = LaunchdDisabledList.read(userID: userID, root: systemRoot).list
            return StartupInventory(directories: directories, disabled: disabled)
                .scan(reporting: reporting)
                .items
        })
    }

    public func scan(reporting: @escaping (URL) -> Void = { _ in }) -> Result {
        Result(
            records: items(reporting)
                .filter { !$0.job.declaresNothing }
                .map { item in
                    PersistenceRecord(
                        item: item,
                        programPath: item.signedPath,
                        writability: item.signedPath.map(writabilityOf) ?? .notChecked
                    )
                }
        )
    }

    public static func writability(of path: String) -> ProgramWritability {
        let url = URL(fileURLWithPath: path)
        guard !PrivacyGate.isGated(url) else { return .notChecked }
        guard FileManager.default.fileExists(atPath: path) else { return .notChecked }
        if access(path, W_OK) == 0 { return .programFile }
        if access(url.deletingLastPathComponent().path, W_OK) == 0 { return .enclosingFolder }
        return .no
    }
}
