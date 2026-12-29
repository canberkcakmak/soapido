import Foundation

public protocol EstimatedFigure {
    var displayedEstimateBytes: Int64? { get }
    var isPartialMeasurement: Bool { get }
}

public struct EstimateTotal: Sendable, Equatable, Codable {
    public let bytes: Int64
    public let isLowerBound: Bool

    public init(bytes: Int64, isLowerBound: Bool) {
        self.bytes = bytes
        self.isLowerBound = isLowerBound
    }

    public static let zero = EstimateTotal(bytes: 0, isLowerBound: false)
}

public extension Sequence where Element: EstimatedFigure {
    var estimateTotal: EstimateTotal {
        reduce(EstimateTotal.zero) { total, figure in
            EstimateTotal(
                bytes: total.bytes + (figure.displayedEstimateBytes ?? 0),
                isLowerBound: total.isLowerBound
                    || figure.isPartialMeasurement
                    || figure.displayedEstimateBytes == nil
            )
        }
    }
}
