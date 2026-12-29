import AppKit
import CleanerKit
import SwiftUI

struct UninstallBatchDetail: View {
    @Environment(CleanerStore.self) private var store
    let urls: [URL]
    let module: CleanerStore.Module?
    let onClear: () -> Void

    @State private var isQuitting = false
    @State private var quitFailures: [String: ApplicationQuitter.Outcome] = [:]

    private var isMeasuring: Bool { module?.state != .ready }

    private func column(for url: URL) -> ApplicationColumn {
        guard let module else { return .measuring }
        return ApplicationColumn.make(module: module, groups: store.groups(in: module, ownedBy: url))
    }

    private var items: [CleanupItem] {
        urls.flatMap { Self.items(of: column(for: $0)) }
    }

    static func items(of column: ApplicationColumn) -> [CleanupItem] {
        guard case .rows(let groups, _) = column else { return [] }
        return groups.flatMap(\.items)
    }

    private var heldOpen: [URL] {
        urls.filter { url in Self.isHeldOpen(Self.items(of: column(for: url))) }
    }

    static func isHeldOpen(_ items: [CleanupItem]) -> Bool {
        items.contains { item in
            item.preconditions.contains { precondition in
                guard case .nothingRunningUnder = precondition.check else { return false }
                return !precondition.isSatisfied
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("uninstall.batch.title", urls.count))
                        .font(.title3.weight(.semibold))
                    if isMeasuring {
                        Text(L("uninstall.action.measuring"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(urls, id: \.path) { url in
                        BatchApplicationSection(
                            url: url,
                            module: module,
                            column: column(for: url),
                            failure: quitFailures[url.path],
                            onForceQuit: { Task { await quitAll(force: true) } }
                        )
                    }
                }
                .pageContent(underRule: true)
            }
            bar
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(urls.prefix(5), id: \.path) { url in
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 24, height: 24)
                }
            }
            Text(summary)
                .foregroundStyle(.secondary)
            Button(L("uninstall.batch.clear"), action: onClear)
                .buttonStyle(.plain)
                .foregroundStyle(Brand.accent)
            Spacer()
            Button {
                if heldOpen.isEmpty {
                    store.planCleanup(of: items)
                } else {
                    Task { await quitAll(force: false) }
                }
            } label: {
                Text(heldOpen.isEmpty
                    ? L("uninstall.batch.action", urls.count)
                    : L("uninstall.batch.quit_first", urls.count))
                    .frame(minWidth: 140)
            }
            .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            .disabled(
                isMeasuring || isQuitting || store.isCleaning
                    || (heldOpen.isEmpty && !store.cleanupPromise(of: items).isExecutable)
            )
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var summary: String {
        guard let total = store.cleanupPromise(of: items).total else {
            return L("uninstall.batch.count", urls.count)
        }
        return L("uninstall.batch.summary", urls.count, total.formatted)
    }

    private func quitAll(force: Bool) async {
        isQuitting = true
        defer { isQuitting = false }
        var failures: [String: ApplicationQuitter.Outcome] = [:]
        for url in heldOpen {
            let outcome = await ApplicationQuitter.quit(url, force: force)
            if outcome != .quit { failures[url.path] = outcome }
        }
        quitFailures = failures
        await store.remeasureAndWait(ScanModule.uninstaller.id)
        guard failures.isEmpty,
              let fresh = store.modules.first(where: { $0.id == ScanModule.uninstaller.id })
        else { return }
        store.planCleanup(of: urls.flatMap { url in
            Self.items(of: ApplicationColumn.make(module: fresh, groups: store.groups(in: fresh, ownedBy: url)))
        })
    }
}

private struct BatchApplicationSection: View {
    @Environment(CleanerStore.self) private var store
    let url: URL
    let module: CleanerStore.Module?
    let column: ApplicationColumn
    let failure: ApplicationQuitter.Outcome?
    let onForceQuit: () -> Void

    @State private var isExpanded = false

    private var name: String { url.deletingPathExtension().lastPathComponent }

    private var items: [CleanupItem] { UninstallBatchDetail.items(of: column) }

    private var caption: String {
        switch column {
        case .measuring:
            return L("uninstall.action.measuring")
        case .nothingRemovable:
            return L("uninstall.gone")
        case .rows:
            let count = store.selectionCount(of: items)
            let selected = L("ui.selected_count", count.selected, count.listed)
            guard let total = store.cleanupPromise(of: items).total else { return selected }
            return "\(selected) · \(total.formatted)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(Brand.snap) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(name).font(.callout.weight(.semibold))
                            if UninstallBatchDetail.isHeldOpen(items) {
                                Text(L("uninstall.batch.open"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Brand.attention)
                            }
                        }
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let failure {
                failureBanner(failure)
            }

            if isExpanded, let module {
                switch column {
                case .rows(let groups, let notes):
                    ForEach(groups) { group in
                        GroupCard(module: module, group: group)
                    }
                    NotesList(notes: notes.filter { $0.id != ApplicationColumn.cachesNoteID })
                case .nothingRemovable(let notes, _):
                    NotesList(notes: notes)
                case .measuring:
                    EmptyView()
                }
            }
        }
        .padding(14)
        .cardSurface()
    }

    private func failureBanner(_ outcome: ApplicationQuitter.Outcome) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Brand.attention)
            Group {
                switch outcome {
                case .stillRunning(let process): Text(L("uninstall.quit.still_running", process))
                case .notPermitted(let process): Text(L("uninstall.quit.not_permitted", process))
                case .quit: EmptyView()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if case .stillRunning = outcome {
                Button(L("uninstall.quit.force"), action: onForceQuit)
            }
        }
        .font(.callout)
        .padding(12)
        .background(Brand.attentionWash, in: Brand.card)
    }
}

private extension CleanupPromise {
    var total: EstimateTotal? {
        switch self {
        case .here(let bytes), .elsewhere(let bytes):
            return bytes
        case .split(let here, let elsewhere):
            return EstimateTotal(
                bytes: here.bytes + elsewhere.bytes,
                isLowerBound: here.isLowerBound || elsewhere.isLowerBound
            )
        case .nothingSelected, .nothingExecutable:
            return nil
        }
    }
}
