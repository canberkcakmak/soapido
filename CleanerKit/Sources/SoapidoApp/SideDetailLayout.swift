import CleanerKit
import SwiftUI

struct SideDetailLayout<Main: View, Detail: View>: View {
    let isOpen: Bool
    let detailWidth: (CGFloat) -> CGFloat
    var inset: CGFloat = 0
    let onClose: () -> Void
    @ViewBuilder let main: (_ fullWidth: CGFloat, _ mainWidth: CGFloat) -> Main
    @ViewBuilder let detail: () -> Detail

    @State private var isPanelOpen = false
    @State private var hasPanelArrived = false
    @State private var panelMove = 0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let panelWidth = detailWidth(width)
            ZStack(alignment: .topLeading) {
                main(width, isPanelOpen ? max(width - panelWidth - Brand.sideDetailGap, 0) : width)
                panel
                    .frame(width: panelWidth, height: geometry.size.height)
                    .clipped()
                    .frame(width: width, alignment: .trailing)
                    .allowsHitTesting(isOpen)
            }
            .animation(Brand.slide, value: isOpen)
        }
        .onAppear {
            isPanelOpen = isOpen
            hasPanelArrived = isOpen
        }
        .onChange(of: isOpen) { _, open in
            movePanel(open: open)
        }
    }

    @ViewBuilder
    private var panel: some View {
        if isPanelOpen, isOpen {
            if hasPanelArrived {
                detail()
                    .padding(.top, inset)
                    .padding(.leading, 16)
                    .padding(.trailing, inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(alignment: .topTrailing) {
                        closeButton
                            .padding(.top, inset)
                            .padding(.trailing, inset)
                    }
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Brand.cardStroke)
                            .frame(width: Brand.hairline)
                    }
                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing)))
            } else {
                PanelArrivalBar()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: SideDetailHeader<EmptyView, EmptyView>.closeRoom, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("ui.detail.close"))
    }

    private func movePanel(open: Bool) {
        panelMove += 1
        let move = panelMove
        hasPanelArrived = false
        withAnimation(Brand.slide, completionCriteria: .logicallyComplete) {
            isPanelOpen = open
        } completion: {
            guard open, move == panelMove else { return }
            withAnimation(Brand.slide) { hasPanelArrived = true }
        }
    }
}

private struct PanelArrivalBar: View {
    @Environment(\.tabTint) private var tabTint
    @State private var isFilled = false

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Brand.trackFill)
            Capsule()
                .fill(tabTint)
                .scaleEffect(x: isFilled ? 1 : 0, anchor: .leading)
        }
        .frame(width: 120, height: 4)
        .onAppear {
            withAnimation(Brand.slide) { isFilled = true }
        }
    }
}

struct SideDetailHeader<Leading: View, Below: View>: View {
    static var closeRoom: CGFloat { 22 }

    let title: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var below: Below

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                below
            }
            Spacer(minLength: 0)
        }
        .padding(.trailing, Self.closeRoom + 8)
    }
}

extension View {
    func closesDetail(_ close: @escaping () -> Void) -> some View {
        background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
        }
    }
}

struct DetailScroll<Content: View>: View {
    @Environment(\.layoutDirection) private var direction
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, direction)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
