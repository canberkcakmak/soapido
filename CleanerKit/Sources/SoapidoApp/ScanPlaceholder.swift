import CleanerKit
import SwiftUI

struct ScanPlaceholder: View {
    @Environment(CleanerStore.self) private var store
    let restingSymbolName: String

    var body: some View {
        if store.isScanning {
            ContentUnavailableView {
                Label(L("ui.scan_in_progress"), systemImage: restingSymbolName)
            } description: {
                Text(L("ui.scan_in_progress.detail"))
            }
        } else {
            ContentUnavailableView {
                Label(L("ui.no_scan_yet"), systemImage: restingSymbolName)
            } description: {
                Text(L("ui.no_scan_yet.detail"))
            } actions: {
                Button(store.scanActionLabel) { store.startRefresh() }
                    .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
                    .disabled(!store.canStartScan)
            }
        }
    }
}

struct RunningCount: View {
    let module: CleanerStore.Module

    var body: some View {
        if module.partialItemCount > 0 {
            Text(L("ui.item_count.so_far", module.partialItemCount))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

struct BlankLine<Content: View>: View {
    var font: Font = .body
    var alignment: Alignment = .leading
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: alignment) {
            Text(verbatim: " ")
                .font(font)
                .accessibilityHidden(true)
            content
        }
    }
}

struct PendingFigure: View {
    private static let width: CGFloat = 58
    private static let thickness: CGFloat = 8

    var body: some View {
        Capsule()
            .fill(Brand.trackFill)
            .frame(width: Self.width, height: Self.thickness)
            .accessibilityHidden(true)
    }
}
