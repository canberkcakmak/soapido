import CleanerKit
import SwiftUI

struct ModuleStateView: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module
    let onOpenAccess: () -> Void

    var body: some View {
        switch module.state {
        case .scanning:
            ContentUnavailableView {
                Label(L("ui.scan_in_progress"), systemImage: module.symbolName)
            } description: {
                Text(L("ui.scan_in_progress.module_detail"))
            }

        case .stopped:
            ContentUnavailableView {
                Label(L("ui.scan_stopped"), systemImage: module.symbolName)
            } description: {
                Text(L("module.stopped.title"))
            }

        case .unavailable(let reason):
            ContentUnavailableView {
                Label(L("module.unavailable.title"), systemImage: "minus.circle")
            } description: {
                Text(reason)
            } actions: {
                if let recovery = ModuleRecovery.offer(forModuleID: module.id) {
                    Button(recovery.title, action: recovery.perform)
                }
            }

        case .needsPermission(let name):
            ContentUnavailableView {
                Label(L("module.permission.title", name), systemImage: "lock")
            } description: {
                Text(L("access.cost"))
            } actions: {
                Button(L("access.open"), action: onOpenAccess)
            }

        case .ready:
            ContentUnavailableView {
                Label(L("module.empty.title"), systemImage: "checkmark.circle")
            } description: {
                Text(module.failures.isEmpty ? L("module.empty.body") : L("module.empty.partial"))
            }
        }
    }
}

struct ModuleFailureBanner: View {
    let failures: [ScanFailure]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Label(L("module.failure.title"), systemImage: "exclamationmark.triangle")
                    .font(.callout.weight(.semibold))
                Text(L("module.failure.body"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(failures) { failure in
                VStack(alignment: .leading, spacing: 1) {
                    Text(failure.title)
                        .font(.callout)
                    Text(failure.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .cardSurface()
    }
}
