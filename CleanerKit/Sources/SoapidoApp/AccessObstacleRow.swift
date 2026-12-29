import AppKit
import CleanerKit
import SwiftUI

struct AccessObstacleRow: View {
    let obstacle: AccessObstacle
    var showsSystemReason: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(obstacle.url.path.displayedFilePath)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)

                HStack(spacing: 10) {
                    if let root = obstacle.root, root.path != obstacle.url.path {
                        Text(L("access.root", root.path.displayedFilePath))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if showsSystemReason, let reason = obstacle.systemReason {
                        Text(reason)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button(L("access.reveal")) {
                NSWorkspace.shared.selectFile(
                    nil,
                    inFileViewerRootedAtPath: obstacle.url.deletingLastPathComponent().path
                )
            }
            .controlSize(.small)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
    }
}
