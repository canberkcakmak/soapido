import CleanerKit
import Foundation

enum GroupSymbol {
    static func name(for groupID: String) -> String {
        switch groupID {
        case CacheGroup.xcode: return "hammer"
        case CacheGroup.simulator: return "iphone"
        case CacheGroup.androidDevices: return "candybarphone"
        case CacheGroup.packageManagers: return "shippingbox"
        case CacheGroup.systemCaches: return "gearshape"
        case CacheGroup.temporary: return "clock.arrow.circlepath"
        case CacheGroup.notes, JunkGroup.notes, StartupGroup.notes, SecurityGroup.notes,
             AIGroup.notes, DockerGroup.notes, BrowserGroup.notes, UninstallGroup.notes,
             ProjectGroup.notes:
            return "info.circle"
        case DockerGroup.images: return "square.3.layers.3d"
        case DockerGroup.containers: return "shippingbox.fill"
        case DockerGroup.volumes: return "cylinder.split.1x2"
        case DockerGroup.buildCache: return "hammer.circle"
        case DockerGroup.diskImage: return "externaldrive"
        case BrowserGroup.safari, BrowserGroup.chrome, BrowserGroup.brave, BrowserGroup.edge,
             BrowserGroup.firefox:
            return "globe"
        case JunkGroup.trash: return "trash"
        case JunkGroup.deviceBackups: return "iphone.gen3"
        case JunkGroup.firmware: return "arrow.down.app"
        case JunkGroup.mail: return "envelope"
        case JunkGroup.downloads: return "arrow.down.circle"
        case JunkGroup.installers: return "shippingbox.and.arrow.backward"
        case AIGroup.models: return "cube"
        case AIGroup.tooling: return "terminal"
        case AIGroup.records: return "text.bubble"
        case AIGroup.residue: return "app.dashed"
        case ProjectGroup.stale: return "hammer"
        case StartupGroup.session: return "person.badge.clock"
        case StartupGroup.machine: return "building.2"
        case StartupGroup.scheduled: return "calendar.badge.clock"
        case StartupGroup.leftovers: return "shippingbox.and.arrow.backward"
        case SecurityGroup.protection: return "shield.lefthalf.filled"
        case SecurityGroup.applications: return "app.badge.checkmark"
        case SecurityGroup.persistence: return "powerplug"
        case SecurityGroup.recent: return "clock.badge.questionmark"
        case DiskMapGroup.roots: return "square.grid.2x2"
        case LargeFileGroup.duplicates: return "doc.on.doc"
        case LargeFileGroup.largest: return "arrow.up.left.and.arrow.down.right"
        case LargeFileGroup.old: return "calendar.badge.clock"
        case LargeFileGroup.virtualDisks: return "externaldrive.badge.questionmark"
        case LargeFileGroup.packages: return "shippingbox"
        case UninstallGroup.application: return "app.badge"
        case UninstallGroup.shared: return "person.2"
        case UninstallGroup.system: return "gearshape.2"
        case UninstallGroup.leftovers: return "shippingbox.and.arrow.backward"
        case CleanupGroups.memoryStatus: return "gauge.with.dots.needle.50percent"
        case CleanupGroups.memoryProcesses: return "memorychip"
        default: return "folder"
        }
    }
}
