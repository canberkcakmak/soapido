import CleanerKit
import SwiftUI

struct DiskRing: View {
    /// Optional: a failed capacity read must not show as "0 bytes free".
    let usedBytes: Int64?
    let totalBytes: Int64?
    let reclaimable: EstimateTotal
    var isScanning: Bool = false
    var diameter: CGFloat = 188
    var legendWidth: CGFloat?
    var showsLegend = true

    struct Readout: Equatable {
        let usedFraction: Double
        let text: String
        let caption: String
        let showsReclaimable: Bool

        init(usedBytes: Int64?, totalBytes: Int64?, reclaimable: EstimateTotal) {
            let used = Double(usedBytes ?? 0)
            let total = Double(totalBytes ?? 0)
            usedFraction = total > 0 ? min(used / total, 1) : 0

            showsReclaimable = reclaimable.bytes > 0
            if showsReclaimable {
                text = reclaimable.formatted
                caption = L("ui.reclaimable")
            } else if let totalBytes, let usedBytes {
                text = (totalBytes - usedBytes).formattedBytes
                caption = L("ui.free")
            } else {
                text = AppVersion.unknownMarker
                caption = L("ui.disk_unavailable")
            }
        }
    }

    private var readout: Readout {
        Readout(usedBytes: usedBytes, totalBytes: totalBytes, reclaimable: reclaimable)
    }

    private var lineWidth: CGFloat { diameter * 0.1 }

    static let smallestLabelled: CGFloat = 120

    private var isLabelled: Bool { diameter >= Self.smallestLabelled }

    var body: some View {
        let readout = self.readout
        return VStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Brand.trackFill, lineWidth: lineWidth)

                RingReading(
                    diameter: diameter,
                    lineWidth: lineWidth,
                    isTravelling: isScanning,
                    head: readout.usedFraction
                )

                VStack(spacing: 1) {
                    Text(readout.text)
                        .font(.system(size: diameter * 0.16, weight: .semibold))
                        .foregroundStyle(readout.showsReclaimable ? Brand.accent : .primary)
                        .contentTransition(.numericText())
                        .animation(Brand.settle, value: reclaimable.bytes)
                    if isLabelled {
                        Text(readout.caption)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .id(readout.showsReclaimable)
                .transition(.opacity)
            }
            .frame(width: diameter, height: diameter)
            .padding(lineWidth / 2)
            .animation(Brand.settle, value: readout.showsReclaimable)

            if isLabelled && showsLegend {
                RingLegend(
                    rows: RingLegend.rows(
                        usedBytes: usedBytes,
                        totalBytes: totalBytes,
                        isScanning: isScanning
                    )
                )
                .frame(width: legendWidth ?? diameter)
            }
        }
    }
}
