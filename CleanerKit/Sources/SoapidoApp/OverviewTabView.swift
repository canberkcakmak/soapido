import CleanerKit
import SwiftUI

struct OverviewTabView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(InstalledApplicationIndex.self) private var index
    @Environment(DiskGrowthModel.self) private var growth
    let onOpenAccess: () -> Void

    var body: some View {
        TabScaffold(tab: .overview, modules: store.modules, onRescan: store.startRefresh) {
            FocusScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DiskShelf()
                    HStack(alignment: .top, spacing: 12) {
                        ReclaimCard()
                        MemoryReliefCard()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            answers.frame(minWidth: Brand.sideBySideCardWidth)
                        }
                        VStack(spacing: 12) { answers }
                    }
                    LiveStrip()
                    ScanFootnotes(onOpenAccess: onOpenAccess)
                }
                .pageContent()
            }
        } footer: {
            EmptyView()
        }
        .task { await growth.load() }
        .task { await index.refreshIfChanged() }
    }

    @ViewBuilder
    private var answers: some View {
        DiskGrowthCard()
        FindingsCard()
    }
}
