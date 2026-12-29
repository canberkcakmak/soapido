import CleanerKit
import SwiftUI

struct CleanupSheet: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        Group {
            switch store.cleanupPhase {
            case .idle:
                Color.clear
            case .review(let plan):
                PlanReviewView(plan: plan)
            case .running(let progress):
                CleanupProgressView(progress: progress)
            case .finished(let result):
                CleanupResultView(result: result)
            }
        }
        .padding(Brand.gutter)
        .frame(width: 620, height: 560)
        .background(Brand.canvas)
        .interactiveDismissDisabled(store.isCleaning)
    }
}

struct CleanupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .cardSurface()
    }
}
