import CleanerKit
import SwiftUI

struct CleanupProgressView: View {
    let progress: RemovalProgress?

    private var fraction: Double {
        guard let progress, progress.totalPaths > 0 else { return 0 }
        return Double(progress.completedPaths) / Double(progress.totalPaths)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(L("run.progress.title"))
                .font(.title3.weight(.semibold))

            if let progress {
                Text(progress.subject.displayedFilePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Brand.trackFill)
                        Capsule()
                            .fill(Brand.accent)
                            .frame(width: max(geometry.size.width * fraction, 3))
                            .animation(Brand.settle, value: fraction)
                    }
                }
                .frame(height: 4)
                .frame(maxWidth: 360)

                Text(L("run.progress.count", progress.completedPaths, progress.totalPaths))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
