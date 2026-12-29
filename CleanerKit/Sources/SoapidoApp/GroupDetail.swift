import CleanerKit
import SwiftUI

struct GroupReference: Equatable {
    let moduleID: String
    let groupID: String
}

struct GroupDetailRoute {
    let shown: GroupReference?
    let toggle: (GroupReference) -> Void
}

private struct GroupDetailKey: EnvironmentKey {
    static var defaultValue: GroupDetailRoute? { nil }
}

extension EnvironmentValues {
    var groupDetail: GroupDetailRoute? {
        get { self[GroupDetailKey.self] }
        set { self[GroupDetailKey.self] = newValue }
    }
}

struct GroupDetail: View {
    @Environment(\.tabTint) private var tabTint
    let module: CleanerStore.Module
    let group: CleanerStore.Group

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SideDetailHeader(title: group.title) {
                Image(systemName: GroupSymbol.name(for: group.id))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tabTint)
                    .frame(width: 26, height: 26)
            } below: {
                Text(summary)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            DetailScroll {
                VStack(spacing: 0) {
                    GroupItemsList(module: module, group: group)
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var summary: String {
        let count = L("ui.item_count", group.items.count)
        return group.totalBytes.bytes > 0 ? "\(module.title) · \(count) · \(group.totalBytes.formatted)" : "\(module.title) · \(count)"
    }
}
