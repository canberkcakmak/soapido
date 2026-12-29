import CleanerKit
import SwiftUI

struct MemoryRing: View {
    let load: MemoryLoad?
    var idleBytes: Int64 = 0
    var diameter: CGFloat = Brand.heroRingDiameter

    struct Readout: Equatable {
        let usedFraction: Double
        let spilledFraction: Double
        let text: String
        let caption: String
        let showsIdle: Bool

        init(load: MemoryLoad?, idleBytes: Int64) {
            usedFraction = load?.usedFraction ?? 0
            if let load, load.totalBytes > 0, MemoryWording.mentions(spilled: load.spilledBytes) {
                spilledFraction = min(Double(load.spilledBytes) / Double(load.totalBytes), 1)
            } else {
                spilledFraction = 0
            }
            showsIdle = idleBytes > 0
            if showsIdle {
                text = idleBytes.formattedBytes
                caption = L("relief.idle")
            } else if let load {
                text = L("gauge.percent", MenuGauges.percentage(load.usedFraction))
                caption = L("relief.used")
            } else {
                text = " "
                caption = " "
            }
        }
    }

    private var lineWidth: CGFloat { diameter * 0.1 }

    var body: some View {
        let readout = Readout(load: load, idleBytes: idleBytes)
        let soap = RingCapsulePlacement.resting(head: readout.usedFraction)
        ZStack {
            Group {
                Circle().stroke(Brand.trackFill, lineWidth: lineWidth)
                arc(from: 0, to: readout.usedFraction, tint: Brand.measuredArc, width: lineWidth)
                arc(from: 0, to: readout.spilledFraction, tint: Brand.spilledArc, width: lineWidth * 0.4)
                arc(from: soap.start, to: soap.start + soap.sweep, tint: Brand.accent, width: lineWidth)
            }
            .readingClockwise()
            VStack(spacing: 1) {
                Text(readout.text)
                    .font(.system(size: diameter * 0.16, weight: .semibold))
                    .foregroundStyle(readout.showsIdle ? Brand.accent : .primary)
                    .monospacedDigit()
                if diameter >= DiskRing.smallestLabelled {
                    Text(readout.caption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, lineWidth * 1.4)
        }
        .frame(width: diameter, height: diameter)
        .padding(lineWidth / 2)
        .accessibilityElement(children: .combine)
    }

    private func arc(from start: Double, to end: Double, tint: Color, width: CGFloat) -> some View {
        Circle()
            .trim(from: start, to: end)
            .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .opacity(end > start ? 1 : 0)
    }
}
