import CleanerKit
import Foundation

extension EstimateTotal {
    var formatted: String {
        isLowerBound ? L("ui.at_least", bytes.formattedBytes) : bytes.formattedBytes
    }
}

extension EstimatedFigure {
    var formattedEstimate: String {
        guard let bytes = displayedEstimateBytes else { return "?" }
        return EstimateTotal(bytes: bytes, isLowerBound: isPartialMeasurement).formatted
    }
}
