import CleanerKit
import SwiftUI

struct RingLegend: View {
    enum Layer: CaseIterable, Identifiable {
        case free
        case used
        case soap

        var id: Self { self }
    }

    struct Row: Identifiable {
        let id: Layer
        let text: String
        let isStated: Bool
    }

    let rows: [Row]

    static func rows(usedBytes: Int64?, totalBytes: Int64?, isScanning: Bool) -> [Row] {
        let measured = usedBytes != nil && totalBytes != nil
        let used = usedBytes ?? 0
        let total = totalBytes ?? 0
        return [
            Row(
                id: .free,
                text: L("ui.free_of_total", (total - used).formattedBytes, total.formattedBytes),
                isStated: measured
            ),
            Row(id: .used, text: L("ring.used_bytes", used.formattedBytes), isStated: measured),
            Row(
                id: .soap,
                text: L("ring.soap_at", fillPercentage(used: used, total: total)),
                isStated: measured && !isScanning
            )
        ]
    }

    static func fillPercentage(used: Int64, total: Int64) -> Int {
        guard total > 0 else { return 0 }
        return Int((min(Double(used) / Double(total), 1) * 100).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    swatch(row.id)
                    Text(row.text)
                    Spacer(minLength: 0)
                }
                .opacity(row.isStated ? 1 : 0)
                .accessibilityHidden(!row.isStated)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func swatch(_ layer: Layer) -> some View {
        let thickness: CGFloat = 6
        Capsule()
            .fill(fill(layer))
            .frame(width: layer == .soap ? thickness : 16, height: thickness)
            .frame(width: 16, alignment: .leading)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + thickness / 2 }
    }

    private func fill(_ layer: Layer) -> Color {
        switch layer {
        case .free: return Brand.trackFill
        case .used: return Brand.measuredArc
        case .soap: return Brand.accent
        }
    }
}
