import Darwin
import Foundation

public struct SecurityCleaner: Cleaner {
    public let id = "security"
    public var title: String { L("security.module.title") }
    public let dimension = ResourceDimension.security

    private let readProtection: @Sendable () -> SystemProtectionReport
    private let scanApplications: @Sendable (@escaping (URL) -> Void) -> ApplicationInventory.Result
    private let auditPersistence: @Sendable (@escaping (URL) -> Void) -> PersistenceAudit.Result
    private let readSignatureScanner: @Sendable () -> ClamAVAvailability
    private let now: @Sendable () -> Date

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        userID: uid_t = getuid()
    ) {
        let protection = SystemProtectionInventory(systemRoot: systemRoot)
        let applications = ApplicationInventory(
            directories: SecurityCatalogue.applicationDirectories(
                homeDirectory: homeDirectory,
                systemRoot: systemRoot
            )
        )
        let persistence = PersistenceAudit(
            homeDirectory: homeDirectory,
            systemRoot: systemRoot,
            userID: userID
        )
        self.init(
            readProtection: { protection.read() },
            scanApplications: { applications.scan(reporting: $0) },
            auditPersistence: { persistence.scan(reporting: $0) },
            readSignatureScanner: { ClamAV.availability() },
            now: { Date() }
        )
    }

    init(
        readProtection: @escaping @Sendable () -> SystemProtectionReport,
        scanApplications: @escaping @Sendable (@escaping (URL) -> Void) -> ApplicationInventory.Result,
        auditPersistence: @escaping @Sendable (@escaping (URL) -> Void) -> PersistenceAudit.Result,
        readSignatureScanner: @escaping @Sendable () -> ClamAVAvailability = { .absent },
        now: @escaping @Sendable () -> Date
    ) {
        self.readProtection = readProtection
        self.scanApplications = scanApplications
        self.auditPersistence = auditPersistence
        self.readSignatureScanner = readSignatureScanner
        self.now = now
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var items: [CleanupItem] = []
        var failures: [ScanFailure] = []
        let moment = now()

        reporting(ScanProgress(subject: L("group.security.protection"), itemsFound: items.count))
        items.append(contentsOf: protectionRows(readProtection()))
        items.append(signatureScannerRow(readSignatureScanner()))

        let applications = scanApplications { url in
            reporting(ScanProgress(subject: url.path, itemsFound: items.count))
        }
        for failure in applications.failures {
            failures.append(
                ScanFailure(
                    id: "security.failure.applications.\(PathIdentity.slug(failure.url.path))",
                    title: L("security.failure.applications.title"),
                    detail: L("security.failure.applications.detail", failure.url.path)
                )
            )
        }

        let persistence = auditPersistence { url in
            reporting(ScanProgress(subject: url.path, itemsFound: items.count))
        }

        let assessor = BehaviourAssessor(
            applications: applications.records.map(\.url),
            now: moment
        )
        let assessed = persistence.records.map {
            AssessedPersistence(record: $0, assessment: assessor.assess($0))
        }

        let recentApplications = applications.records.filter {
            SecurityCatalogue.isRecent($0.firstSeen, now: moment)
        }
        let olderApplications = applications.records.filter {
            !SecurityCatalogue.isRecent($0.firstSeen, now: moment)
        }
        let recentJobs = assessed.filter {
            SecurityCatalogue.isRecent($0.record.item.job.firstSeen, now: moment)
        }
        let olderJobs = assessed.filter {
            !SecurityCatalogue.isRecent($0.record.item.job.firstSeen, now: moment)
                && ($0.record.isReportable || $0.assessment.isSuspicious)
        }

        let reported = olderApplications.filter { ApplicationFinding.of($0) != .none }
        items.append(contentsOf: reported.map { row(for: $0, groupID: SecurityGroup.applications) })
        if reported.isEmpty {
            items.append(
                nothingFound(
                    id: "security.empty.applications",
                    group: SecurityGroup.applications,
                    title: L("security.empty.applications.title"),
                    warning: L("security.empty.applications.warning")
                )
            )
        }

        items.append(contentsOf: olderJobs.map { row(for: $0, groupID: SecurityGroup.persistence) })
        if olderJobs.isEmpty {
            items.append(
                nothingFound(
                    id: "security.empty.persistence",
                    group: SecurityGroup.persistence,
                    title: L("security.empty.persistence.title"),
                    warning: L("security.empty.persistence.warning")
                )
            )
        }

        items.append(
            contentsOf: recentApplications.map { row(for: $0, groupID: SecurityGroup.recent) }
        )
        items.append(contentsOf: recentJobs.map { row(for: $0, groupID: SecurityGroup.recent) })
        if recentApplications.isEmpty && recentJobs.isEmpty {
            items.append(
                nothingFound(
                    id: "security.empty.recent",
                    group: SecurityGroup.recent,
                    title: L("security.empty.recent.title"),
                    warning: L("security.empty.recent.warning")
                )
            )
        }

        items.append(contentsOf: notes())

        return ScanResult(
            items: items,
            unreadablePaths: applications.failures.map {
                UnreadablePath(url: $0.url, root: nil, errnoValue: $0.errnoValue)
            },
            unreadableFileCount: applications.failures.count,
            failures: failures,
            counts: Self.counts(
                applications: applications.records,
                persistence: persistence,
                assessed: assessed,
                recentApplications: recentApplications.count,
                recentJobs: recentJobs.count
            )
        )
    }

    static func counts(
        applications: [ApplicationRecord],
        persistence: PersistenceAudit.Result,
        assessed: [AssessedPersistence],
        recentApplications: Int,
        recentJobs: Int
    ) -> [ScanCount] {
        [
            ScanCount(
                id: SecurityCount.examined,
                value: applications.count + persistence.records.count
            ),
            ScanCount(
                id: SecurityCount.unvouched,
                value: applications.filter { ApplicationFinding.of($0).isUnvouched }.count
                    + persistence.records.filter { $0.item.signature.isUnvouched }.count
            ),
            ScanCount(
                id: SecurityCount.flagged,
                value: assessed.filter { $0.assessment.isSuspicious }.count
            ),
            ScanCount(id: SecurityCount.recent, value: recentApplications + recentJobs),
        ]
    }

    // MARK: - What macOS itself is doing

    func protectionRows(_ report: SystemProtectionReport) -> [CleanupItem] {
        var rows = [assessmentRow(report.assessment)]
        rows.append(contentsOf: report.components.map(componentRow))
        return rows
    }

    private func assessmentRow(_ state: AssessmentState) -> CleanupItem {
        let value: String
        let warning: String
        switch state {
        case .enabled:
            value = L("security.state.enabled")
            warning = L("security.gatekeeper.enabled.warning")
        case .disabled:
            value = L("security.state.disabled")
            warning = L("security.gatekeeper.disabled.warning")
        case .unknown(let detail):
            value = L("security.state.unknown")
            warning = L("security.gatekeeper.unknown.warning", detail)
        }
        return CleanupItem(
            id: "security.protection.assessment",
            groupID: SecurityGroup.protection,
            title: L("security.gatekeeper.title"),
            path: nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("security.reason.macos_setting")),
            reversibility: .full,
            warning: warning,
            preconditions: [],
            details: [
                CleanupDetail(id: "state", label: L("startup.detail.state"), value: value),
            ],
            finding: Finding(subject: .macosSetting, standing: .stated)
        )
    }

    private func componentRow(_ component: ProtectionComponent) -> CleanupItem {
        var details: [CleanupDetail] = []
        if component.isInstalled {
            details = [
                CleanupDetail(
                    id: "version",
                    label: L("security.detail.version"),
                    value: component.version ?? L("security.version.unknown")
                ),
                CleanupDetail(
                    id: "updated",
                    label: L("security.detail.updated"),
                    value: component.updatedAt.map(DateText.day) ?? L("security.updated.unknown")
                ),
            ]
        }
        return CleanupItem(
            id: "security.protection.\(component.kind.rawValue)",
            groupID: SecurityGroup.protection,
            title: Self.title(of: component.kind),
            path: nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("security.reason.macos_setting")),
            reversibility: .full,
            warning: component.isInstalled
                ? Self.warning(of: component.kind)
                : L("security.component.absent.warning"),
            preconditions: [],
            details: details,
            finding: Finding(subject: .macosReading, standing: .stated)
        )
    }

    func signatureScannerRow(_ availability: ClamAVAvailability) -> CleanupItem {
        var details: [CleanupDetail] = []
        let warning: String
        switch availability {
        case .installed(let executable, let version):
            details = [
                CleanupDetail(
                    id: "version",
                    label: L("security.detail.version"),
                    value: version
                ),
                CleanupDetail(
                    id: "program",
                    label: L("security.detail.program"),
                    value: executable.path
                ),
            ]
            warning = L("security.clamav.row.installed.warning")
        case .absent:
            warning = L(
                "security.clamav.row.absent.warning",
                ClamAV.installCommand,
                ClamAV.databaseCommand
            )
        }
        return CleanupItem(
            id: "security.protection.signature-scanner",
            groupID: SecurityGroup.protection,
            title: L("security.clamav.title"),
            path: nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("security.clamav.row.reason")),
            reversibility: .full,
            warning: warning,
            preconditions: [],
            details: details,
            finding: Finding(subject: .macosReading, standing: .stated)
        )
    }

    static func title(of kind: ProtectionComponent.Kind) -> String {
        switch kind {
        case .signatures: return L("security.component.signatures.title")
        case .remediator: return L("security.component.remediator.title")
        case .removalTool: return L("security.component.removal_tool.title")
        }
    }

    static func warning(of kind: ProtectionComponent.Kind) -> String {
        switch kind {
        case .signatures: return L("security.component.signatures.warning")
        case .remediator: return L("security.component.remediator.warning")
        case .removalTool: return L("security.component.removal_tool.warning")
        }
    }

    // MARK: - One application

    func row(for record: ApplicationRecord, groupID: String) -> CleanupItem {
        let finding = ApplicationFinding.of(record)
        return CleanupItem(
            id: "security.app.\(PathIdentity.slug(PathIdentity.canonical(record.url)))",
            groupID: groupID,
            title: record.name,
            path: record.url,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("security.reason.not_removed")),
            reversibility: .full,
            warning: Self.warning(for: finding),
            preconditions: [],
            details: Self.details(for: record),
            finding: Finding(
                subject: .application,
                standing: .of(finding, signature: record.signature.signature)
            )
        )
    }

    static func warning(for finding: ApplicationFinding) -> String? {
        switch finding {
        case .unsigned: return L("security.finding.unsigned")
        case .anonymous: return L("security.finding.anonymous")
        // As text: `%d` would add a thousands separator to the status code.
        case .signatureBroken(let status):
            return L("security.finding.signature_broken", String(status))
        case .contentsAltered(let status):
            return L("security.finding.contents_altered", String(status))
        case .contentsMissing(let status):
            return L("security.finding.contents_missing", String(status))
        case .notarisationRevoked: return L("security.finding.notarisation_revoked")
        case .notarisationAbsent: return L("security.finding.notarisation_absent")
        case .unreadable: return L("security.finding.unreadable")
        case .none: return nil
        }
    }

    static func details(for record: ApplicationRecord) -> [CleanupDetail] {
        var details: [CleanupDetail] = [
            CleanupDetail(
                id: "location",
                label: L("security.detail.location"),
                value: record.url.deletingLastPathComponent().path
            ),
            CleanupDetail(
                id: "signature",
                label: L("startup.detail.signature"),
                value: record.signature.signature.label
            ),
        ]
        if let team = record.signature.teamIdentifier {
            details.append(
                CleanupDetail(id: "team", label: L("security.detail.team"), value: team)
            )
        }
        details.append(
            CleanupDetail(
                id: "notarisation",
                label: L("security.detail.notarisation"),
                value: record.signature.notarisation.label
            )
        )
        details.append(
            CleanupDetail(
                id: "origin",
                label: L("security.detail.origin"),
                value: Self.originText(record.provenance)
            )
        )
        if let address = record.provenance.addresses.first {
            details.append(
                CleanupDetail(
                    id: "where-from",
                    label: L("security.detail.where_from"),
                    value: address
                )
            )
        }
        details.append(
            CleanupDetail(
                id: "first-seen",
                label: L("startup.detail.first_seen"),
                value: record.firstSeen.map(DateText.day) ?? L("startup.first_seen.unknown")
            )
        )
        return details
    }

    static func originText(_ provenance: DownloadProvenance) -> String {
        if provenance.isFromAppStore { return L("security.origin.app_store") }
        guard provenance.isQuarantined else { return L("security.origin.none") }
        switch (provenance.agent, provenance.arrivedAt) {
        case (.some(let agent), .some(let date)):
            return L("security.origin.quarantine", agent, DateText.day(date))
        case (.some(let agent), .none):
            return L("security.origin.quarantine.agent", agent)
        case (.none, .some(let date)):
            return L("security.origin.quarantine.date", DateText.day(date))
        case (.none, .none):
            return L("security.origin.quarantine.bare")
        }
    }

    // MARK: - One thing that starts by itself

    func row(for assessed: AssessedPersistence, groupID: String) -> CleanupItem {
        let finding = assessed.record
        let job = finding.item.job
        return CleanupItem(
            id: "security.persistence.\(PathIdentity.slug(PathIdentity.canonical(job.url)))",
            groupID: groupID,
            title: job.label ?? job.url.lastPathComponent,
            path: job.url,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("security.reason.switch_elsewhere")),
            reversibility: .full,
            warning: Self.warning(for: assessed),
            preconditions: [],
            details: Self.details(for: assessed),
            finding: Finding(
                subject: .startupItem,
                standing: .of(finding.item.signature, assessment: assessed.assessment)
            )
        )
    }

    static func warning(for assessed: AssessedPersistence) -> String? {
        let finding = assessed.record
        var sentences: [String] = []
        if assessed.assessment.isSuspicious {
            sentences.append(L("security.behaviour.suspicious", assessed.assessment.traits.count))
        }
        switch finding.item.signature {
        case .unreadable: sentences.append(L("security.finding.unreadable"))
        case .missing: sentences.append(L("security.warning.program_missing"))
        case .unsigned, .adHoc, .script, .broken:
            sentences.append(L("security.warning.unvouched"))
        case .apple, .identified, .gated: break
        }
        if finding.runsAsRootFromAWritablePlace {
            sentences.append(L("security.warning.root_writable"))
        } else if finding.writability.isWritable {
            sentences.append(L("security.warning.writable"))
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    static func details(for assessed: AssessedPersistence) -> [CleanupDetail] {
        let finding = assessed.record
        let job = finding.item.job
        var details: [CleanupDetail] = [
            CleanupDetail(
                id: "runs",
                label: L("startup.detail.runs"),
                value: CommandRedaction.display(job.command)
            ),
            CleanupDetail(
                id: "signature",
                label: L("startup.detail.signature"),
                value: finding.item.signature.label
            ),
            CleanupDetail(
                id: "writable",
                label: L("security.detail.writable"),
                value: finding.writability.label
            ),
            CleanupDetail(
                id: "runs-as",
                label: L("security.detail.runs_as"),
                value: job.domain.requiresAdministrator
                    ? L("security.runs_as.root")
                    : L("security.runs_as.session")
            ),
            CleanupDetail(
                id: "state",
                label: L("startup.detail.state"),
                value: finding.item.isOn ? L("startup.state.on") : L("startup.state.off")
            ),
            CleanupDetail(
                id: "first-seen",
                label: L("startup.detail.first_seen"),
                value: job.firstSeen.map(DateText.day) ?? L("startup.first_seen.unknown")
            ),
            CleanupDetail(
                id: "found-in",
                label: L("startup.detail.found_in"),
                value: job.url.path
            ),
        ]
        if let program = finding.programPath, job.command.count > 1 {
            details.insert(
                CleanupDetail(
                    id: "program",
                    label: L("security.detail.program"),
                    value: program
                ),
                at: 1
            )
        }
        if !assessed.assessment.traits.isEmpty {
            details.append(
                CleanupDetail(
                    id: "traits",
                    label: L("security.detail.traits"),
                    value: assessed.assessment.traits.map(\.label).joined(separator: " · ")
                )
            )
        }
        return details
    }

    // MARK: - Rows about the list itself

    private func nothingFound(
        id: String,
        group: String,
        title: String,
        warning: String
    ) -> CleanupItem {
        note(id: id, group: group, title: title, warning: warning, reason: L("security.empty.reason"))
    }

    private func notes() -> [CleanupItem] {
        [
            note(
                id: "security.note.not-a-scanner",
                group: SecurityGroup.notes,
                title: L("security.note.not_a_scanner.title"),
                warning: L("security.note.not_a_scanner.warning"),
                reason: L("security.note.not_a_scanner.reason")
            ),
            note(
                id: "security.note.never-clean",
                group: SecurityGroup.notes,
                title: L("security.note.never_clean.title"),
                warning: L("security.note.never_clean.warning"),
                reason: L("security.note.never_clean.reason")
            ),
            note(
                id: "security.note.behaviour",
                group: SecurityGroup.notes,
                title: L("security.note.behaviour.title"),
                warning: L(
                    "security.note.behaviour.warning",
                    BehaviourAssessment.traitsRequiredForSuspicion
                ),
                reason: L("security.note.behaviour.reason")
            ),
            note(
                id: "security.note.records",
                group: SecurityGroup.notes,
                title: L("security.note.records.title"),
                warning: L("security.note.records.warning"),
                reason: L("security.note.records.reason")
            ),
            note(
                id: "security.note.scope",
                group: SecurityGroup.notes,
                title: L("security.note.scope.title"),
                warning: L("security.note.scope.warning"),
                reason: L("security.note.scope.reason")
            ),
        ]
    }

    private func note(
        id: String,
        group: String,
        title: String,
        warning: String,
        reason: String
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: group,
            title: title,
            path: nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .full,
            warning: warning,
            preconditions: [],
            finding: Finding(subject: .note, standing: .stated)
        )
    }
}
