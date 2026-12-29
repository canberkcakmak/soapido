import SwiftUI

struct NetworkFlowFrame {
    struct Band: Equatable {
        let key: String
        var fromTop: CGFloat
        var toTop: CGFloat
        var thickness: CGFloat
        var pulse: Float
        let isAITool: Bool

        static func key(left: String, right: String) -> String {
            left + "|" + right
        }
    }

    var bands: [Band] = []

    init(_ layout: NetworkFlowLayout) {
        bands = zip(layout.links, layout.bands).map { link, band in
            let leftNode = layout.left[link.left]
            let rightNode = layout.right[link.right]
            return Band(
                key: Band.key(left: leftNode.id, right: rightNode.id),
                fromTop: band.fromTop,
                toTop: band.toTop,
                thickness: band.thickness,
                pulse: Self.pulse(rate: link.rateIn + link.rateOut),
                isAITool: leftNode.highlighted
            )
        }
    }

    static func pulse(rate: Double) -> Float {
        guard rate >= 1 else { return 0 }
        let strength = Brand.flowPulseStrength
        return strength.lowerBound + (strength.upperBound - strength.lowerBound) * Float(busyness(rate))
    }

    func bandIndex(at location: CGPoint, from start: CGFloat, to end: CGFloat) -> Int? {
        bands.lastIndex { $0.contains(location, from: start, to: end) }
    }

    private static func busyness(_ rate: Double) -> Double {
        min(log10(1 + max(rate, 0)) / 6, 1)
    }
}

extension NetworkFlowFrame.Band {
    private static let segments = 32
    private static let minimumHitHeight: CGFloat = 8

    func contains(_ location: CGPoint, from start: CGFloat, to end: CGFloat) -> Bool {
        guard end > start, (start...end).contains(location.x) else { return false }
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<20 {
            let u = (low + high) / 2
            if edge(at: u, from: start, to: end).x < location.x { low = u } else { high = u }
        }
        let u = (low + high) / 2
        let top = edge(at: u, from: start, to: end).y
        let reach = max((Self.minimumHitHeight - thickness) / 2, 0)
        return (top - reach...top + thickness + reach).contains(location.y)
    }

    private func edge(at u: CGFloat, from start: CGFloat, to end: CGFloat) -> CGPoint {
        let v = 1 - u
        let middle = (start + end) / 2
        return CGPoint(
            x: v * v * v * start + 3 * v * v * u * middle + 3 * v * u * u * middle + u * u * u * end,
            y: fromTop + (toTop - fromTop) * (3 * v * u * u + u * u * u)
        )
    }

    func path(from start: CGFloat, to end: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let upper = (0...Self.segments).map { edge(at: CGFloat($0) / CGFloat(Self.segments), from: start, to: end) }
        path.addLines(between: upper + upper.reversed().map { CGPoint(x: $0.x, y: $0.y + thickness) })
        path.closeSubpath()
        return path
    }
}
