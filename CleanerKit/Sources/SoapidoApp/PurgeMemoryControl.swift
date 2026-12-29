import CleanerKit
import SwiftUI

/// Empties macOS's file cache.
struct PurgeMemoryButton: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        Button {
            Task { await store.purgeMemory() }
        } label: {
            Text(L("menu.memory.purge"))
                .fixedSize()
        }
        .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
        .disabled(store.purgeStatus == .working)
    }
}

struct PurgeStatusLine: View {
    @Environment(CleanerStore.self) private var store
    let font: Font

    var body: some View {
        Group {
            switch store.purgeStatus {
            case .idle:
                EmptyView()
            case .working:
                Text(L("memory.purge.working"))
            case .freed(let result):
                Text(result.freedAnything
                    ? L("menu.memory.purge.freed", result.freedBytes.formattedBytes)
                    : L("menu.memory.purge.nothing"))
            case .needsApproval:
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("memory.helper.approval"))
                    Button(L("memory.helper.open_settings")) { store.openHelperApproval() }
                        .buttonStyle(.link)
                }
            case .unavailable:
                Text(L("memory.helper.unavailable"))
            case .failed(let reason):
                Text(reason).foregroundStyle(Brand.failure)
            }
        }
        .font(font)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
