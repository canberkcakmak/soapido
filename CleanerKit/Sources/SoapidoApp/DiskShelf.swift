import CleanerKit
import SwiftUI

struct DiskShelf: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        if store.volumes.count > 1 {
            GlanceSection(title: L("ui.disks")) {
                VStack(spacing: 0) {
                    ForEach(Array(store.volumes.enumerated()), id: \.element.id) { index, volume in
                        if index > 0 {
                            Divider().opacity(Brand.quietRuleOpacity)
                        }
                        DiskShelfRow(
                            volume: volume,
                            reclaimable: store.selectedBytes(onVolume: volume)
                        )
                        .padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 16)
                .cardSurface()
            }
        }
    }
}

private struct DiskShelfRow: View {
    let volume: VolumeReading
    let reclaimable: EstimateTotal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Brand.accent)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(volume.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(facts)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Text(L(
                    "ui.free_of_total",
                    volume.availableBytes.formattedBytes,
                    volume.totalBytes.formattedBytes
                ))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            CapacityBar(
                usedShare: share(volume.usedBytes),
                reclaimableShare: min(share(reclaimable.bytes), share(volume.usedBytes))
            )
        }
    }

    private var facts: String {
        var parts = [volume.isInternal ? L("ui.volume.internal") : L("ui.volume.external")]
        if volume.isBoot { parts.append(L("ui.volume.boot")) }
        if volume.isReadOnly { parts.append(L("ui.volume.read_only")) }
        if reclaimable.bytes > 0 {
            parts.append(L("ui.volume.cleanable", reclaimable.formatted))
        }
        return parts.joined(separator: " · ")
    }

    private func share(_ bytes: Int64) -> Double {
        guard volume.totalBytes > 0 else { return 0 }
        return min(Double(bytes) / Double(volume.totalBytes), 1)
    }
}

struct CapacityBar: View {
    let usedShare: Double
    let reclaimableShare: Double

    private static let thickness: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.trackFill)
                Capsule()
                    .fill(Brand.measuredArc)
                    .frame(width: Self.length(usedShare, in: width))
                Capsule()
                    .fill(Brand.accent)
                    .frame(width: Self.length(reclaimableShare, in: width))
                    .offset(x: Self.reclaimableOffset(
                        used: usedShare, reclaimable: reclaimableShare, in: width
                    ))
                    .animation(Brand.settle, value: reclaimableShare)
            }
        }
        .frame(height: Self.thickness)
    }

    static func length(_ share: Double, in width: CGFloat) -> CGFloat {
        guard share > 0, width > 0 else { return 0 }
        return min(max(width * share, thickness), width)
    }

    static func reclaimableOffset(
        used: Double, reclaimable: Double, in width: CGFloat
    ) -> CGFloat {
        max(length(used, in: width) - length(reclaimable, in: width), 0)
    }
}
