import CleanerKit
import Foundation

enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case cleanup
    case applications
    case space
    case memory
    case network
    case maintenance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L("tab.overview")
        case .cleanup: return L("tab.cleanup")
        case .applications: return L("tab.applications")
        case .space: return L("tab.space")
        case .memory: return L("tab.memory")
        case .network: return L("tab.network")
        case .maintenance: return L("tab.maintenance")
        }
    }

    var purpose: String {
        switch self {
        case .overview: return L("tab.overview.purpose")
        case .cleanup: return L("tab.cleanup.purpose")
        case .applications: return L("tab.applications.purpose")
        case .space: return L("tab.space.purpose")
        case .memory: return L("tab.memory.purpose")
        case .network: return L("tab.network.purpose")
        case .maintenance: return L("tab.maintenance.purpose")
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .cleanup: return "sparkles"
        case .applications: return "square.grid.2x2"
        case .space: return "internaldrive"
        case .memory: return "waveform.path.ecg"
        case .network: return "point.3.connected.trianglepath.dotted"
        case .maintenance: return "wrench.and.screwdriver"
        }
    }

    var modules: [ScanModule] {
        switch self {
        case .overview: return []
        case .cleanup: return [.cache, .userJunk, .aiResidue, .projectArtifacts, .docker, .browserPrivacy]
        case .applications: return [.uninstaller, .startup, .security, .aiPermissions]
        case .space: return [.diskMap, .largeAndDuplicate]
        case .memory: return [.memory, .devServers]
        case .network, .maintenance: return []
        }
    }

    var moduleIDs: [String] { modules.map(\.id) }

    static func tab(of moduleID: String) -> AppTab {
        allCases.first { $0.moduleIDs.contains(moduleID) } ?? .cleanup
    }
}
