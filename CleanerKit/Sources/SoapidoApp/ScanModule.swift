import CleanerKit
import Foundation

enum ScanModule: String, CaseIterable, Identifiable {
    case cache
    case userJunk = "user-junk"
    case aiResidue = "ai-residue"
    case projectArtifacts = "project-artifacts"
    case docker
    case largeAndDuplicate = "large-and-duplicate"
    case browserPrivacy = "browser-privacy"
    case uninstaller
    case startup
    case security
    case diskMap = "disk-map"
    case memory
    case devServers = "dev-servers"
    case aiPermissions = "ai-permissions"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cache: return L("cache.module.title")
        case .userJunk: return L("junk.module.title")
        case .aiResidue: return L("ai.module.title")
        case .docker: return L("docker.module.title")
        case .largeAndDuplicate: return L("large.module.title")
        case .browserPrivacy: return L("browser.module.title")
        case .projectArtifacts: return L("project.module.title")
        case .uninstaller: return L("uninstall.module.title")
        case .startup: return L("startup.module.title")
        case .security: return L("security.module.title")
        case .diskMap: return L("map.module.title")
        case .memory: return L("memory.module.title")
        case .devServers: return L("server.module.title")
        case .aiPermissions: return L("permission.module.title")
        }
    }

    var symbolName: String {
        switch self {
        case .cache: return "internaldrive"
        case .userJunk: return "trash"
        case .aiResidue: return "brain"
        case .docker: return "cube.transparent"
        case .largeAndDuplicate: return "doc.on.doc"
        case .browserPrivacy: return "globe"
        case .projectArtifacts: return "hammer"
        case .uninstaller: return "xmark.app"
        case .startup: return "powerplug"
        case .security: return "shield.lefthalf.filled"
        case .diskMap: return "square.grid.2x2"
        case .memory: return "memorychip"
        case .devServers: return "network"
        case .aiPermissions: return "lock.shield"
        }
    }

    var removesAnything: Bool {
        switch self {
        case .diskMap, .aiPermissions: return false
        case .cache, .userJunk, .aiResidue, .docker, .largeAndDuplicate,
             .browserPrivacy, .projectArtifacts, .uninstaller, .startup, .security, .memory, .devServers:
            return true
        }
    }
}
