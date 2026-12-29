import Foundation

enum OnboardingPermission: String, CaseIterable, Identifiable {
    case fullDiskAccess
    case personalFolders
    case finder
    case notifications

    var id: String { rawValue }
}

enum OnboardingPage: Hashable {
    case welcome
    case overview
    case step(OnboardingPermission)
    case done

    static func following(
        _ current: OnboardingPermission?,
        settled: Set<OnboardingPermission>
    ) -> OnboardingPage {
        let order = OnboardingPermission.allCases
        let start = current.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let next = order[start...].first { !settled.contains($0) }
        return next.map(OnboardingPage.step) ?? .done
    }

    static func preceding(_ current: OnboardingPermission) -> OnboardingPage {
        let order = OnboardingPermission.allCases
        guard let index = order.firstIndex(of: current), index > 0 else { return .overview }
        return .step(order[index - 1])
    }

    var storedValue: String {
        switch self {
        case .welcome: return "welcome"
        case .overview: return "overview"
        case .step(let permission): return "step." + permission.rawValue
        case .done: return "done"
        }
    }

    init?(storedValue: String) {
        switch storedValue {
        case "welcome": self = .welcome
        case "overview": self = .overview
        case "done": self = .done
        default:
            let prefix = "step."
            guard storedValue.hasPrefix(prefix),
                  let permission = OnboardingPermission(rawValue: String(storedValue.dropFirst(prefix.count)))
            else { return nil }
            self = .step(permission)
        }
    }
}
