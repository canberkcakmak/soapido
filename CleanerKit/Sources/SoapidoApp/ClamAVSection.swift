import AppKit
import CleanerKit
import SwiftUI

@MainActor
@Observable
final class SignatureScanState {
    enum Phase: Equatable {
        case unread
        case absent
        case ready(version: String, executable: URL)
        case running(command: String)
        case finished(ClamAVReport)
    }

    private(set) var phase: Phase = .unread
    private var scan: ClamAVScan?

    func probe() async {
        guard phase == .unread else { return }
        let availability = await Task.detached(priority: .userInitiated) {
            ClamAV.availability()
        }.value
        guard phase == .unread else { return }
        switch availability {
        case .installed(let executable, let version):
            phase = .ready(version: version, executable: executable)
        case .absent:
            phase = .absent
        }
    }

    func start(scanning directories: [URL]) {
        guard case .ready(_, let executable) = phase, !directories.isEmpty else { return }
        let run = ClamAVScan(executable: executable, directories: directories)
        scan = run
        phase = .running(command: run.command)
        Task {
            let report = await Task.detached(priority: .userInitiated) { run.run() }.value
            guard scan === run else { return }
            scan = nil
            phase = .finished(report)
        }
    }

    func cancel() {
        scan?.cancel()
    }

    func clearResult(version: String, executable: URL) {
        guard case .finished = phase else { return }
        phase = .ready(version: version, executable: executable)
    }
}

struct ClamAVSection: View {
    @State private var state = SignatureScanState()
    @State private var found: (version: String, executable: URL)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            body(of: state.phase)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .task {
            await state.probe()
            if case .ready(let version, let executable) = state.phase {
                found = (version, executable)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Brand.accent)
                .frame(width: 26, height: 26)
                .background(Brand.accentWash, in: Brand.control)
            Text(L("security.clamav.title"))
                .font(.callout.weight(.semibold))
            Spacer(minLength: 10)
            trailingControl
        }
    }

    @ViewBuilder
    private var trailingControl: some View {
        switch state.phase {
        case .unread:
            Text(L("security.clamav.probing"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .absent:
            Text(L("security.clamav.absent.title"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .ready:
            Button(L("security.clamav.choose")) { chooseAndScan() }
                .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
        case .running:
            HStack(spacing: 10) {
                Text(L("security.clamav.running"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(L("security.clamav.stop")) { state.cancel() }
                    .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
            }
        case .finished:
            if let found {
                Button(L("security.clamav.choose")) {
                    state.clearResult(version: found.version, executable: found.executable)
                    chooseAndScan()
                }
                .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
            }
        }
    }

    @ViewBuilder
    private func body(of phase: SignatureScanState.Phase) -> some View {
        switch phase {
        case .unread:
            EmptyView()
        case .absent:
            VStack(alignment: .leading, spacing: 10) {
                Text(L("security.clamav.absent.detail"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                command(L("security.clamav.install.label"), ClamAV.installCommand)
                command(L("security.clamav.database.label"), ClamAV.databaseCommand)
            }
        case .ready(let version, _):
            Text(version)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .running(let command):
            printed(label: L("security.clamav.command"), text: command)
        case .finished(let report):
            VStack(alignment: .leading, spacing: 10) {
                printed(label: L("security.clamav.command"), text: report.command)
                outcome(report.outcome)
                if !report.output.isEmpty {
                    printed(label: L("security.clamav.output"), text: report.output)
                }
                Text(L("security.clamav.verbatim"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func outcome(_ outcome: ClamAVOutcome) -> some View {
        let sentence: String
        switch outcome {
        case .noSignaturesMatched: sentence = L("security.clamav.outcome.none")
        case .signaturesMatched: sentence = L("security.clamav.outcome.matched")
        case .failed: sentence = L("security.clamav.outcome.failed")
        }
        return HStack(alignment: .top, spacing: 9) {
            Capsule()
                .fill(outcome == .noSignaturesMatched ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.attention))
                .frame(width: 2.5)
            Text(sentence)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func command(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Brand.canvas, in: Brand.control)
            Spacer(minLength: 0)
        }
    }

    private func printed(label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.tertiary)
            ScrollView(.vertical) {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: Self.printedHeight)
            .padding(10)
            .background(Brand.canvas, in: Brand.control)
        }
    }

    private static let printedHeight: CGFloat = 180

    private func chooseAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L("security.clamav.choose")
        panel.message = L("security.clamav.choose.prompt")
        guard panel.runModal() == .OK else { return }
        state.start(scanning: panel.urls)
    }
}
