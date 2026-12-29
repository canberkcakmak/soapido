import AppKit
import CleanerKit
import SwiftUI

struct CleanupResultView: View {
    @Environment(CleanerStore.self) private var store
    let result: RemovalRunResult

    private static let namedProblemPaths = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("result.title")).font(.title2.weight(.semibold))

            gain

            Text(L("result.summary", result.removedCount, result.skippedCount, result.failedCount))
                .font(.callout)
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(result.items) { item in
                        ResultRow(item: item, namedProblemPaths: Self.namedProblemPaths)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            footer
        }
    }

    private var gain: some View {
        CleanupCard {
            CleanupGain(result: result)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            OpenTrashButton(result: result)
            Button(L("result.close")) { store.closeCleanup() }
                .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
                .keyboardShortcut(.defaultAction)
        }
        .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
    }
}

struct OpenTrashButton: View {
    let result: RemovalRunResult

    var body: some View {
        if let trashed = result.trashURLs.first {
            // One URL: Finder opens a window per parent directory.
            Button(L("result.open_trash")) {
                NSWorkspace.shared.activateFileViewerSelecting([trashed])
            }
        }
    }
}

struct CleanupGain: View {
    let result: RemovalRunResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let single = result.singleGain {
                oneVolume(single)
            } else {
                everyVolume
            }

            if result.recordedBytes > 0 {
                Text(L("result.recorded_total", result.recordedBytes.formattedBytes))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if result.removedAnythingThroughACall {
                Text(L("result.removed_by_call"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if result.movedAnythingToTheTrash {
                Text(L("plan.trash.note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func oneVolume(_ gain: VolumeGain) -> some View {
        if let realised = gain.gainBytes {
            if realised > 0 {
                Text(realised.formattedBytes)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(L("result.gain.label"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(L("result.gain.caption"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("result.gain.none"))
                    .font(.title3.weight(.semibold))
                Text(L("result.gain.delta", realised.formattedBytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(L("result.gain.unknown", gain.failure ?? ""))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var everyVolume: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("result.gain.label"))
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(result.gains) { gain in
                if let bytes = gain.gainBytes {
                    Text(L("result.gain.volume", gain.displayName, bytes.formattedBytes))
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                } else {
                    Text(L("result.gain.volume_unknown", gain.displayName, gain.failure ?? ""))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(L("result.gain.per_volume"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ResultRow: View {
    let item: RemovalItemResult
    let namedProblemPaths: Int

    private var problems: [RemovalAttempt] {
        item.attempts.filter { attempt in
            switch attempt.outcome {
            case .removed: return false
            case .skipped, .failed: return true
            }
        }
    }

    private var glyph: (name: String, tint: Color) {
        if item.failedCount > 0 { return ("exclamationmark.triangle", Brand.failure) }
        if item.removedCount == 0 { return ("minus.circle", .secondary) }
        return ("checkmark.circle", Brand.accent)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: glyph.name)
                .foregroundStyle(glyph.tint)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .lineLimit(2)
                    .truncationMode(.middle)

                if item.attempts.count > 1 {
                    Text(L("result.summary", item.removedCount, item.skippedCount, item.failedCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if item.removedCount > 0 {
                    Text(item.action == .delete ? L("result.removed.permanent") : L("result.removed.trash"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(problems.prefix(namedProblemPaths)) { attempt in
                    VStack(alignment: .leading, spacing: 1) {
                        if item.attempts.count > 1 {
                            Text(attempt.subject.displayedFilePath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Text(Self.reason(of: attempt.outcome))
                            .font(.caption)
                            .foregroundStyle(Self.tint(of: attempt.outcome))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if problems.count > namedProblemPaths {
                    Text(L("result.more_paths", problems.count - namedProblemPaths))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(logFailures, id: \.self) { failure in
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(Brand.attention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            if item.recordedBytes > 0 {
                Text(item.recordedBytes.formattedBytes)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var logFailures: [String] {
        item.attempts.compactMap { attempt in
            guard case .removed(let record, let failure) = attempt.outcome, failure != nil else {
                return nil
            }
            return L("error.removal.log_failed", record.path.displayedFilePath)
        }
    }

    private static func reason(of outcome: RemovalOutcome) -> String {
        switch outcome {
        case .removed: return ""
        case .skipped(let reason): return reason
        case .failed(let reason): return L("result.failed", reason)
        }
    }

    private static func tint(of outcome: RemovalOutcome) -> AnyShapeStyle {
        isFailure(outcome) ? AnyShapeStyle(Brand.failure) : AnyShapeStyle(.secondary)
    }

    private static func isFailure(_ outcome: RemovalOutcome) -> Bool {
        if case .failed = outcome { return true }
        return false
    }
}
