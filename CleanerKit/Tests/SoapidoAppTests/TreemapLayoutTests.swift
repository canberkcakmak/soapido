import CoreGraphics
import XCTest
@testable import SoapidoApp

final class TreemapLayoutTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    private func slices(_ weights: [Int64]) -> [TreemapSlice] {
        TreemapLayout.slices(of: weights, in: bounds)
    }

    func testEveryRectangleIsWorthItsShareOfTheWhole() {
        let weights: [Int64] = [50, 25, 15, 10]
        let total = Double(weights.reduce(0, +))
        let area = Double(bounds.width * bounds.height)

        for slice in slices(weights) {
            let expected = Double(weights[slice.index]) / total * area
            XCTAssertEqual(
                Double(slice.rect.width * slice.rect.height),
                expected,
                accuracy: expected * 0.01,
                "slice \(slice.index)"
            )
        }
    }

    func testTheRectanglesFillTheFrameWithoutOverlapping() {
        let laid = slices([40, 30, 20, 7, 3])

        for slice in laid {
            XCTAssertGreaterThanOrEqual(slice.rect.minX, bounds.minX - 0.01)
            XCTAssertGreaterThanOrEqual(slice.rect.minY, bounds.minY - 0.01)
            XCTAssertLessThanOrEqual(slice.rect.maxX, bounds.maxX + 0.01)
            XCTAssertLessThanOrEqual(slice.rect.maxY, bounds.maxY + 0.01)
        }
        for (first, second) in pairs(of: laid) {
            let overlap = first.rect.intersection(second.rect)
            XCTAssertLessThanOrEqual(
                Double(overlap.width * overlap.height),
                1,
                "\(first.index) and \(second.index) overlap"
            )
        }
        XCTAssertEqual(
            laid.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) },
            Double(bounds.width * bounds.height),
            accuracy: 1
        )
    }

    func testTheRectanglesAreCloseEnoughToSquareToBeAimedAt() {
        for slice in slices([40, 30, 20, 7, 3]) {
            let ratio = Double(max(slice.rect.width, slice.rect.height))
                / Double(min(slice.rect.width, slice.rect.height))
            XCTAssertLessThan(ratio, 5, "slice \(slice.index) came out as a strip")
        }
    }

    func testWhatWeighsNothingGetsNoRectangle() {
        XCTAssertEqual(slices([10, 0, 5]).map(\.index), [0, 2])
        XCTAssertEqual(slices([0, 0]).count, 0)
        XCTAssertEqual(slices([-4, 10]).map(\.index), [1])
    }

    func testAFrameWithNoRoomProducesNothing() {
        XCTAssertTrue(TreemapLayout.slices(of: [1, 2], in: .zero).isEmpty)
        XCTAssertTrue(
            TreemapLayout.slices(of: [1, 2], in: CGRect(x: 0, y: 0, width: 100, height: 0)).isEmpty
        )
    }

    func testTheIndicesComeBackInTheOrderTheyWereGiven() {
        XCTAssertEqual(slices([1, 90, 9]).map(\.index), [0, 1, 2])
    }

    private func pairs(of slices: [TreemapSlice]) -> [(TreemapSlice, TreemapSlice)] {
        var pairs: [(TreemapSlice, TreemapSlice)] = []
        for (offset, slice) in slices.enumerated() {
            for other in slices.dropFirst(offset + 1) { pairs.append((slice, other)) }
        }
        return pairs
    }
}
