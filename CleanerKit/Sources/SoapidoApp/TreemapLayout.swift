import CoreGraphics

struct TreemapSlice: Equatable, Identifiable {
    let index: Int
    let rect: CGRect

    var id: Int { index }
}

/// Squarified treemap (Bruls, Huizing and van Wijk).
enum TreemapLayout {
    static func slices(of weights: [Int64], in bounds: CGRect) -> [TreemapSlice] {
        let weighted = weights.enumerated()
            .filter { $0.element > 0 }
            .sorted { $0.element > $1.element }
        guard !weighted.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }

        let total = weighted.reduce(0.0) { $0 + Double($1.element) }
        let scale = Double(bounds.width) * Double(bounds.height) / total
        let areas = weighted.map { (index: $0.offset, area: Double($0.element) * scale) }

        var slices: [TreemapSlice] = []
        var remaining = bounds
        var row: [(index: Int, area: Double)] = []

        for entry in areas {
            let side = Double(min(remaining.width, remaining.height))
            if row.isEmpty || worstRatio(of: row + [entry], side: side) <= worstRatio(of: row, side: side) {
                row.append(entry)
            } else {
                remaining = place(row: row, in: remaining, into: &slices)
                row = [entry]
            }
        }
        if !row.isEmpty {
            remaining = place(row: row, in: remaining, into: &slices)
        }
        return slices.sorted { $0.index < $1.index }
    }

    private static func worstRatio(of row: [(index: Int, area: Double)], side: Double) -> Double {
        guard side > 0 else { return .greatestFiniteMagnitude }
        let sum = row.reduce(0.0) { $0 + $1.area }
        guard sum > 0 else { return .greatestFiniteMagnitude }
        let largest = row.map(\.area).max() ?? 0
        let smallest = row.map(\.area).min() ?? 0
        guard smallest > 0 else { return .greatestFiniteMagnitude }
        let squared = sum * sum
        return max(side * side * largest / squared, squared / (side * side * smallest))
    }

    private static func place(
        row: [(index: Int, area: Double)],
        in rect: CGRect,
        into slices: inout [TreemapSlice]
    ) -> CGRect {
        let sum = row.reduce(0.0) { $0 + $1.area }
        guard sum > 0, rect.width > 0, rect.height > 0 else { return rect }

        if rect.width >= rect.height {
            let width = min(CGFloat(sum / Double(rect.height)), rect.width)
            var top = rect.minY
            for (offset, entry) in row.enumerated() {
                let isLast = offset == row.count - 1
                let bottom = isLast
                    ? rect.maxY
                    : min(top + CGFloat(entry.area / Double(width)), rect.maxY)
                slices.append(
                    TreemapSlice(
                        index: entry.index,
                        rect: CGRect(x: rect.minX, y: top, width: width, height: max(0, bottom - top))
                    )
                )
                top = bottom
            }
            return CGRect(
                x: rect.minX + width,
                y: rect.minY,
                width: rect.width - width,
                height: rect.height
            )
        }

        let height = min(CGFloat(sum / Double(rect.width)), rect.height)
        var left = rect.minX
        for (offset, entry) in row.enumerated() {
            let isLast = offset == row.count - 1
            let right = isLast
                ? rect.maxX
                : min(left + CGFloat(entry.area / Double(height)), rect.maxX)
            slices.append(
                TreemapSlice(
                    index: entry.index,
                    rect: CGRect(x: left, y: rect.minY, width: max(0, right - left), height: height)
                )
            )
            left = right
        }
        return CGRect(
            x: rect.minX,
            y: rect.minY + height,
            width: rect.width,
            height: rect.height - height
        )
    }
}
