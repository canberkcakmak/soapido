import CleanerKit
import SwiftUI

enum NetworkSelection: Equatable {
    case application(String)
    case company(String)
    case otherApplications
    case otherCompanies
    case flow(application: String, company: String)

    init(left: NetworkFlowLayout.Node, right: NetworkFlowLayout.Node) {
        switch (left.isOther, right.isOther) {
        case (false, false): self = .flow(application: left.id, company: right.id)
        case (false, true): self = .application(left.id)
        case (true, false): self = .company(right.id)
        case (true, true): self = .otherApplications
        }
    }

    func resolves(in applications: [NetworkModel.Application], layout: NetworkFlowLayout) -> Bool {
        switch self {
        case .application(let id):
            return applications.contains { $0.id == id }
        case .company(let name):
            return applications.contains { $0.destinations.contains { $0.id == name } }
        case .flow(let id, let name):
            return applications.contains { $0.id == id && $0.destinations.contains { $0.id == name } }
        case .otherApplications:
            return layout.left.contains(where: \.isOther)
        case .otherCompanies:
            return layout.right.contains(where: \.isOther)
        }
    }

    var applicationID: String? {
        switch self {
        case .application(let id), .flow(let id, _): return id
        default: return nil
        }
    }
}

struct NetworkFlowDiagram: View {
    let applications: [NetworkModel.Application]
    @Binding var selection: NetworkSelection?
    var showsTraffic = true

    var body: some View {
        let layout = NetworkFlowLayout(applications: applications)
        let frame = NetworkFlowFrame(layout)
        SideDetailLayout(
            isOpen: selection != nil,
            detailWidth: { _ in Brand.flowDetailWidth },
            onClose: { selection = nil }
        ) { width, chartWidth in
            // Scaled by a layer transform: a resized NSView learns its width only after the animation.
            NetworkFlowBands(
                frame: frame,
                litKeys: litKeys(in: layout),
                width: width,
                chartWidth: chartWidth,
                showsTraffic: showsTraffic
            )
            .frame(width: width, height: layout.height)
            NetworkFlowChart(layout: layout, frame: frame, chartWidth: chartWidth, selection: $selection)
                .frame(width: chartWidth, height: layout.height)
        } detail: {
            if let selection {
                NetworkSelectionDetail(
                    selection: selection,
                    applications: applications,
                    layout: layout,
                    onSelect: { self.selection = $0 }
                )
            }
        }
        .animation(Brand.slide, value: selection)
        .frame(height: layout.height)
        .onChange(of: selection?.resolves(in: applications, layout: layout) ?? true) { _, resolves in
            if !resolves { selection = nil }
        }
    }

    private func litKeys(in layout: NetworkFlowLayout) -> Set<String>? {
        guard let selection else { return nil }
        return Set(layout.links.compactMap { link -> String? in
            let left = layout.left[link.left]
            let right = layout.right[link.right]
            let isLit: Bool
            switch selection {
            case .application(let id): isLit = left.id == id
            case .company(let name): isLit = right.id == name
            case .otherApplications: isLit = left.isOther
            case .otherCompanies: isLit = right.isOther
            case .flow(let id, let name): isLit = left.id == id && right.id == name
            }
            return isLit ? NetworkFlowFrame.Band.key(left: left.id, right: right.id) : nil
        })
    }
}

private struct NetworkFlowChart: View {
    @Environment(\.layoutDirection) private var direction
    let layout: NetworkFlowLayout
    let frame: NetworkFlowFrame
    let chartWidth: CGFloat
    @Binding var selection: NetworkSelection?

    var body: some View {
        let rightEdge = NetworkFlowLayout.bandEnd(chartWidth: chartWidth)
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in pick(at: location, bandsEnd: rightEdge) }
            ForEach(Array(layout.left.enumerated()), id: \.element.id) { index, node in
                nodeButton(node, selecting: node.isOther ? .otherApplications : .application(node.id)) {
                    NetworkFlowNodeView(node: node, bar: layout.leftBars[index], slot: layout.leftSlots[index], isApplicationSide: true, isDimmed: isDimmed(left: node))
                }
                .offset(y: layout.leftSlots[index].lowerBound)
            }
            ForEach(Array(layout.right.enumerated()), id: \.element.id) { index, node in
                nodeButton(node, selecting: node.isOther ? .otherCompanies : .company(node.id)) {
                    NetworkFlowNodeView(node: node, bar: layout.rightBars[index], slot: layout.rightSlots[index], isApplicationSide: false, isDimmed: isDimmed(right: node))
                }
                .offset(x: rightEdge, y: layout.rightSlots[index].lowerBound)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func pick(at location: CGPoint, bandsEnd: CGFloat) {
        let point = direction == .rightToLeft ? CGPoint(x: chartWidth - location.x, y: location.y) : location
        guard let index = frame.bandIndex(at: point, from: NetworkFlowLayout.bandStart, to: bandsEnd) else {
            selection = nil
            return
        }
        let link = layout.links[index]
        let chosen = NetworkSelection(left: layout.left[link.left], right: layout.right[link.right])
        selection = selection == chosen ? nil : chosen
    }

    private func nodeButton<Label: View>(
        _ node: NetworkFlowLayout.Node,
        selecting chosen: NetworkSelection,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            selection = selection == chosen ? nil : chosen
        } label: {
            label()
        }
        .buttonStyle(.plain)
    }

    private func isDimmed(left node: NetworkFlowLayout.Node) -> Bool {
        switch selection {
        case .application(let id), .flow(let id, _): return node.id != id
        case .otherApplications: return !node.isOther
        default: return false
        }
    }

    private func isDimmed(right node: NetworkFlowLayout.Node) -> Bool {
        switch selection {
        case .company(let name), .flow(_, let name): return node.id != name
        case .otherCompanies: return !node.isOther
        default: return false
        }
    }
}

private struct NetworkFlowNodeView: View {
    let node: NetworkFlowLayout.Node
    let bar: ClosedRange<CGFloat>
    let slot: ClosedRange<CGFloat>
    let isApplicationSide: Bool
    let isDimmed: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isApplicationSide {
                label
                barView
            } else {
                barView
                label
            }
        }
        .frame(
            width: (isApplicationSide ? NetworkFlowLayout.applicationLabelWidth : NetworkFlowLayout.companyLabelWidth)
                + NetworkFlowLayout.nodeWidth,
            height: slot.upperBound - slot.lowerBound,
            alignment: isApplicationSide ? .trailing : .leading
        )
        .opacity(isDimmed ? Brand.disabledOpacity : 1)
        .singleTarget()
        .help(node.title)
    }

    private var barView: some View {
        Rectangle()
            .fill(isApplicationSide ? NetworkFlowLayout.tint(isAITool: node.highlighted) : Brand.neutralTint)
            .frame(width: NetworkFlowLayout.nodeWidth, height: max(bar.upperBound - bar.lowerBound, 1))
    }

    private var label: some View {
        HStack(spacing: 6) {
            if !isApplicationSide, let bundlePath = node.bundlePath { icon(bundlePath) }
            VStack(alignment: isApplicationSide ? .trailing : .leading, spacing: 1) {
                Text(node.shortTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(node.detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if isApplicationSide, let bundlePath = node.bundlePath { icon(bundlePath) }
        }
    }

    private func icon(_ bundlePath: String) -> some View {
        AppIcon(bundlePath: bundlePath, size: 18)
    }
}
