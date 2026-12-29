import AppKit
import CleanerKit
import Foundation

@MainActor
@Observable
final class ProblemReportModel {
    enum Handoff: Equatable {
        case mailOpened
        case revealed
    }

    static let supportAddress = "support@soapido.com"

    private(set) var factLines = ""
    private(set) var report: String?
    private(set) var handoff: Handoff?
    private(set) var failure: String?
    var message = ""

    @ObservationIgnored private var mail: (service: NSSharingService, delegate: MailHandoff)?

    func collect(store: CleanerStore) async {
        store.refreshHelperState()
        let facts = Self.facts(helper: store.helperState)
        factLines = ProblemReport.factLines(facts)
        report = await Task.detached(priority: .userInitiated) {
            ProblemReport.collect(facts: facts)
        }.value
    }

    func send() {
        guard let report else { return }
        failure = nil
        let file: URL
        do {
            file = try Self.write(report)
        } catch {
            CleanerLog.app.error("problem report not written: \(error.localizedDescription, privacy: .public)")
            failure = L("report.write_failed", error.localizedDescription)
            return
        }
        let words = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let items: [Any] = words.isEmpty ? [file] : [words, file]
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: items) else {
            reveal(file)
            return
        }
        let delegate = MailHandoff { [weak self] error in
            CleanerLog.app.error("mail draft not opened: \(error.localizedDescription, privacy: .public)")
            self?.reveal(file)
        }
        service.delegate = delegate
        service.recipients = [Self.supportAddress]
        service.subject = L("report.mail.subject", AppVersion.current.displayShortVersion)
        mail = (service, delegate)
        handoff = .mailOpened
        service.perform(withItems: items)
    }

    private func reveal(_ file: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.supportAddress, forType: .string)
        handoff = .revealed
    }

    private static func facts(helper: PrivilegedHelperState) -> [(label: String, value: String)] {
        let version = AppVersion.current
        let system = SystemFacts.current()
        return [
            ("Soapido", "\(version.displayShortVersion) (\(version.displayBuild))"),
            ("macOS", system.systemVersion),
            ("Model", SystemFacts.model ?? AppVersion.unknownMarker),
            ("Chip", system.chip ?? AppVersion.unknownMarker),
            ("Memory", system.memoryBytes.formattedBytes),
            ("Disk", disk()),
            ("Language", Locale.preferredLanguages.first ?? AppVersion.unknownMarker),
            ("Full Disk Access", "\(FullDiskAccessProbe().status())"),
            ("Memory helper", "\(helper)"),
        ]
    }

    private static func disk() -> String {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        do {
            let free = try VolumeCapacity.availableBytes(for: home)
            let total = try VolumeCapacity.totalBytes(for: home)
            return "\(free.formattedBytes) free of \(total.formattedBytes)"
        } catch {
            return "not read: \(error.localizedDescription)"
        }
    }

    private static func write(_ report: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soapido-report-\(formatter.string(from: Date())).txt")
        try report.write(to: file, atomically: true, encoding: .utf8)
        return file
    }
}

@MainActor
private final class MailHandoff: NSObject, NSSharingServiceDelegate {
    private let onFailure: (any Error) -> Void

    init(onFailure: @escaping (any Error) -> Void) {
        self.onFailure = onFailure
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        onFailure(error)
    }
}
