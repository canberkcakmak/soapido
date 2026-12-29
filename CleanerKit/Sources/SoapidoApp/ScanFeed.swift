import CleanerKit
import SwiftUI

struct ScanFeed: View {
    let lines: [CleanerStore.ScanFeedLine]
    var isOpen: Bool

    var height: CGFloat { CGFloat(CleanerStore.feedLength) * Self.lineHeight }

    private static let lineHeight: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                Text(line.subject.displayedFilePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .opacity(Brand.feedFade(step: index, of: CleanerStore.feedLength))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height, alignment: .top)
        .clipped()
        .opacity(isOpen ? 1 : 0)
        .animation(Brand.settle, value: isOpen)
        .accessibilityHidden(!isOpen)
    }
}
