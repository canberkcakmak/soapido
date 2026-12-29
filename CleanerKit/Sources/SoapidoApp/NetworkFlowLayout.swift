import CleanerKit
import SwiftUI

struct NetworkFlowLayout {
    struct Node {
        let id: String
        let title: String
        let detail: String
        let bytes: Int64
        let bundlePath: String?
        let highlighted: Bool
        let isOther: Bool

        var shortTitle: String {
            title.count > NetworkFlowLayout.titleLength ? title.prefix(NetworkFlowLayout.titleLength - 1) + "…" : title
        }
    }

    struct Link {
        let left: Int
        let right: Int
        let bytes: Int64
        let rateIn: Double
        let rateOut: Double
    }

    struct Band {
        let fromTop: CGFloat
        let toTop: CGFloat
        let thickness: CGFloat
    }

    static let maximumSide = 7
    static let barBudget: CGFloat = 240
    static let minimumSlot: CGFloat = 36
    static let gap: CGFloat = 8
    static let applicationLabelWidth: CGFloat = 200
    static let companyLabelWidth: CGFloat = 120

    static func tint(isAITool: Bool) -> Color {
        isAITool ? Brand.accent : AppTab.network.tint
    }

    static var bandStart: CGFloat { applicationLabelWidth + nodeWidth }
    static func bandEnd(chartWidth: CGFloat) -> CGFloat { chartWidth - companyLabelWidth - nodeWidth }
    static let nodeWidth: CGFloat = 5
    static let titleLength = 24

    let left: [Node]
    let right: [Node]
    let links: [Link]
    let scale: CGFloat
    let leftBars: [ClosedRange<CGFloat>]
    let rightBars: [ClosedRange<CGFloat>]
    let leftSlots: [ClosedRange<CGFloat>]
    let rightSlots: [ClosedRange<CGFloat>]
    let height: CGFloat

    init(applications: [NetworkModel.Application]) {
        let other = L("network.other")
        let talking = applications.filter { $0.openBytes > 0 }
        let (leftNodes, sources) = Self.leftSide(of: talking, other: other)
        let (named, hasOther) = Self.namedCompanies(of: talking)
        let pairs = Self.pairs(from: sources, named: named, other: other)
        let companies = Self.companiesInOrder(named, hasOther: hasOther, other: other, pairs: pairs)
        let rightNodes = companies.map { company in
            let bytes = pairs.filter { $0.company == company }.reduce(Int64(0)) { $0 + $1.bytes }
            return Node(id: company, title: company, detail: bytes.formattedBytes, bytes: bytes,
                        bundlePath: nil, highlighted: false, isOther: company == other)
        }
        let links = pairs
            .compactMap { pair -> Link? in
                guard let right = companies.firstIndex(of: pair.company) else { return nil }
                return Link(left: pair.left, right: right, bytes: pair.bytes, rateIn: pair.rateIn, rateOut: pair.rateOut)
            }
            .sorted { ($0.left, $0.right) < ($1.left, $1.right) }

        let total = leftNodes.reduce(Int64(0)) { $0 + $1.bytes }
        let scale = total > 0 ? Self.barBudget / CGFloat(total) : 0
        let leftPlaces = Self.places(of: leftNodes, scale: scale, bands: Self.bandHeights(links, scale: scale, at: \.left))
        let rightPlaces = Self.places(of: rightNodes, scale: scale, bands: Self.bandHeights(links, scale: scale, at: \.right))

        self.left = leftNodes
        self.right = rightNodes
        self.links = links
        self.scale = scale
        self.leftBars = leftPlaces.map(\.bar)
        self.rightBars = rightPlaces.map(\.bar)
        self.leftSlots = leftPlaces.map(\.slot)
        self.rightSlots = rightPlaces.map(\.slot)
        self.height = max(leftPlaces.last?.slot.upperBound ?? 0, rightPlaces.last?.slot.upperBound ?? 0)
    }

    private struct Pair {
        let left: Int
        let company: String
        var bytes: Int64 = 0
        var rateIn: Double = 0
        var rateOut: Double = 0
    }

    private static func leftSide(
        of talking: [NetworkModel.Application],
        other: String
    ) -> (nodes: [Node], sources: [[NetworkModel.Application]]) {
        let fits = talking.count <= maximumSide
        let shown = Array(talking.prefix(fits ? maximumSide : maximumSide - 1))
        let rest = Array(talking.dropFirst(shown.count))
        var nodes = shown.map {
            Node(id: $0.id, title: $0.name, detail: $0.openBytes.formattedBytes, bytes: $0.openBytes,
                 bundlePath: $0.bundlePath, highlighted: $0.aiTool != nil, isOther: false)
        }
        var sources = shown.map { [$0] }
        if !rest.isEmpty {
            let bytes = rest.reduce(Int64(0)) { $0 + $1.openBytes }
            nodes.append(Node(id: other, title: other, detail: bytes.formattedBytes, bytes: bytes,
                              bundlePath: nil, highlighted: false, isOther: true))
            sources.append(rest)
        }
        return (nodes, sources)
    }

    private static func namedCompanies(of talking: [NetworkModel.Application]) -> (named: [String], hasOther: Bool) {
        var totals: [String: Int64] = [:]
        for destination in talking.flatMap(\.destinations) { totals[destination.id, default: 0] += destination.bytes }
        let ranked = totals.sorted { $0.value > $1.value }.map(\.key)
        guard ranked.count > maximumSide else { return (ranked, false) }
        return (Array(ranked.prefix(maximumSide - 1)), true)
    }

    private static func pairs(from sources: [[NetworkModel.Application]], named: [String], other: String) -> [Pair] {
        var pairs: [String: Pair] = [:]
        for (left, group) in sources.enumerated() {
            for destination in group.flatMap(\.destinations) {
                let company = named.contains(destination.id) ? destination.id : other
                let key = "\(left)|\(company)"
                var pair = pairs[key] ?? Pair(left: left, company: company)
                pair.bytes += destination.bytes
                pair.rateIn += destination.rateIn
                pair.rateOut += destination.rateOut
                pairs[key] = pair
            }
        }
        return Array(pairs.values)
    }

    private static func companiesInOrder(_ named: [String], hasOther: Bool, other: String, pairs: [Pair]) -> [String] {
        var weighted: [String: (sum: Double, weight: Double)] = [:]
        for pair in pairs {
            let bytes = Double(pair.bytes)
            weighted[pair.company, default: (0, 0)].sum += Double(pair.left) * bytes
            weighted[pair.company, default: (0, 0)].weight += bytes
        }
        let centres = weighted.mapValues { $0.weight > 0 ? $0.sum / $0.weight : .greatestFiniteMagnitude }
        return named.sorted { centres[$0, default: .greatestFiniteMagnitude] < centres[$1, default: .greatestFiniteMagnitude] }
            + (hasOther ? [other] : [])
    }

    var bands: [Band] {
        var leftCursor = leftBars.map(\.lowerBound)
        var rightCursor = rightBars.map(\.lowerBound)
        return links.map { link in
            let thickness = Self.thickness(of: link, scale: scale)
            defer {
                leftCursor[link.left] += thickness
                rightCursor[link.right] += thickness
            }
            return Band(fromTop: leftCursor[link.left], toTop: rightCursor[link.right], thickness: thickness)
        }
    }

    private static func thickness(of link: Link, scale: CGFloat) -> CGFloat {
        max(CGFloat(link.bytes) * scale, 1)
    }

    private static func bandHeights(_ links: [Link], scale: CGFloat, at side: KeyPath<Link, Int>) -> [Int: CGFloat] {
        links.reduce(into: [:]) { heights, link in
            heights[link[keyPath: side], default: 0] += thickness(of: link, scale: scale)
        }
    }

    private static func places(
        of nodes: [Node],
        scale: CGFloat,
        bands: [Int: CGFloat]
    ) -> [(bar: ClosedRange<CGFloat>, slot: ClosedRange<CGFloat>)] {
        var top: CGFloat = 0
        return nodes.enumerated().map { index, node in
            let bar = max(CGFloat(node.bytes) * scale, bands[index] ?? 0, 2)
            let slot = max(bar, minimumSlot)
            let barTop = top + (slot - bar) / 2
            defer { top += slot + gap }
            return (barTop...(barTop + bar), top...(top + slot))
        }
    }
}
