import CleanerKit
import SwiftUI

struct GlanceSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
    }
}

struct ScanFootnotes: View {
    @Environment(CleanerStore.self) private var store
    @Environment(Preferences.self) private var preferences
    let onOpenAccess: () -> Void
    var moduleIDs: [String]?

    @State private var isHoveringAccess = false

    private func isInScope(_ id: String) -> Bool {
        moduleIDs.map { $0.contains(id) } ?? true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(preferences.disabledModules.filter { isInScope($0.id) }) { module in
                Label(L("ui.module_disabled", module.title), systemImage: "minus.circle")
            }
            ForEach(store.modules.filter { $0.blockedReason != nil && isInScope($0.id) }) { module in
                Label(
                    L("ui.module_blocked", module.title, module.blockedReason ?? ""),
                    systemImage: "minus.circle"
                )
            }
            if !store.accessReport.isEmpty {
                accessLine
            }
            if let error = store.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var accessLine: some View {
        Button(action: onOpenAccess) {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash")
                Text(L("ui.unreadable_roots", store.accessReport.obstacles.count))
                Text(L("access.open"))
                    .foregroundStyle(Brand.accent)
                Image(systemName: "chevron.forward")
                    .font(.caption2)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(
                Brand.control
                    .fill(isHoveringAccess ? Brand.cardFill : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            withAnimation(Brand.snap) { isHoveringAccess = isHovering }
        }
    }
}
