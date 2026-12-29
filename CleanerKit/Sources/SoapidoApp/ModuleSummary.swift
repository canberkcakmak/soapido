import CleanerKit
import Foundation

enum ModuleSummary: Equatable {
    case notMeasured
    case bytes(ModuleByteSummary)
    case counts(ModuleCountSummary)
    case none
}

struct CountFigure: Identifiable, Equatable {
    let id: String
    let value: Int
    let label: String
    let isAccented: Bool

    init(id: String, value: Int, label: String, isAccented: Bool = false) {
        self.id = id
        self.value = value
        self.label = label
        self.isAccented = isAccented
    }
}

struct ModuleCountSummary: Equatable {
    let figures: [CountFigure]
    let caption: String
}

struct ModuleByteSummary: Equatable {
    let selected: EstimateTotal
    let found: EstimateTotal
    let elsewhere: EstimateTotal
}

enum CleanupPromise: Equatable {
    case nothingSelected
    case nothingExecutable
    case here(EstimateTotal)
    case elsewhere(EstimateTotal)
    case split(here: EstimateTotal, elsewhere: EstimateTotal)

    var isExecutable: Bool {
        switch self {
        case .nothingSelected, .nothingExecutable: return false
        case .here, .elsewhere, .split: return true
        }
    }
}

struct SelectionCount: Equatable {
    let selected: Int
    let listed: Int
}
