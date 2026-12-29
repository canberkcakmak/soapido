import CleanerKit
import SwiftUI

struct ProcessRow: View {
    @Environment(CleanerStore.self) private var store
    let item: CleanupItem
    var showsWarning = true
    var share: Double?

    @State private var isEnding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                Capsule()
                    .fill(markerTint)
                    .frame(width: 3, height: 16)
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !item.details.isEmpty {
                    Text(item.details.map { "\($0.label): \($0.value)" }.joined(separator: " · "))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let share {
                    Meter(fraction: share, tint: markerTint, height: 4)
                        .frame(width: 150)
                }

                if let bytes = item.reclaimableBytes, bytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 80, alignment: .trailing)
                }

                ConfirmingButton {
                    isEnding = true
                    Task {
                        await store.endProcess(itemID: item.id)
                        isEnding = false
                    }
                } label: {
                    MonoChip(text: L("process.end"))
                } armed: {
                    ArmedEndChip()
                }
                .disabled(isEnding)
            }

            if showsWarning, let warning = item.displayedWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private var markerTint: Color { Brand.shareTint(share) }
}
