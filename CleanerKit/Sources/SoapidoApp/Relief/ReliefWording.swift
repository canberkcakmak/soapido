import CleanerKit
import Foundation

extension ReliefCandidate {
    func reasonText(now: Date = Date()) -> String {
        switch reason {
        case .unused(let since):
            let age = RelativeAge.text(for: since, now: now)
            return holder.kind == .agentSession ? L("memory.session.idle", age) : L("relief.reason.unused", age)
        case .resting: return L("relief.reason.resting")
        case .leftBehind: return L("relief.reason.left_behind")
        }
    }
}

extension MemoryHolder {
    var symbolName: String {
        switch kind {
        case .simulator: return Self.deviceSymbols.first { name.contains($0.model) }?.symbol ?? "iphone"
        case .sharedService: return "iphone"
        case .androidDevice: return "candybarphone"
        case .agentSession: return "bubble.left.and.bubble.right"
        case .buildHelper: return "hammer"
        case .family: return parts.first?.symbolName ?? "square.stack"
        case .leftover, .program: return "terminal"
        case .application: return "app"
        }
    }

    private static let deviceSymbols = [
        (model: "iPad", symbol: "ipad"), (model: "Watch", symbol: "applewatch"),
        (model: "Apple TV", symbol: "appletv"), (model: "Vision", symbol: "visionpro"),
    ]
}
