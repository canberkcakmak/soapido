import Foundation

public enum CleanupGroups {
    public static let memoryStatus = "memory.status"
    public static let memoryProcesses = "memory.processes"

    /// Looked up on every call: a static table would freeze the language it was built in.
    public static func title(for id: String?) -> String {
        switch id {
        case memoryStatus: return L("group.memory.status")
        case memoryProcesses: return L("group.memory.processes")
        case ServerGroup.forgotten: return L("group.server.forgotten")
        case ServerGroup.agentLeftovers: return L("group.server.agent_leftovers")
        case PermissionGroup.stale: return L("group.permission.stale")
        case PermissionGroup.granted: return L("group.permission.granted")
        case PermissionGroup.denied: return L("group.permission.denied")
        case PermissionGroup.notes: return L("group.permission.notes")
        case CacheGroup.xcode: return L("group.cache.xcode")
        case CacheGroup.simulator: return L("memory.family.simulators")
        case CacheGroup.androidDevices: return L("memory.family.android")
        case CacheGroup.packageManagers: return L("group.cache.package_managers")
        case CacheGroup.systemCaches: return L("group.cache.system")
        case CacheGroup.temporary: return L("group.cache.temporary")
        case JunkGroup.trash: return L("group.junk.trash")
        case JunkGroup.deviceBackups: return L("group.junk.backups")
        case JunkGroup.firmware: return L("group.junk.firmware")
        case JunkGroup.mail: return L("group.junk.mail")
        case JunkGroup.downloads: return L("group.junk.downloads")
        case JunkGroup.installers: return L("group.junk.installers")
        case DockerGroup.images: return L("group.docker.images")
        case DockerGroup.containers: return L("group.docker.containers")
        case DockerGroup.volumes: return L("group.docker.volumes")
        case DockerGroup.buildCache: return L("group.docker.build_cache")
        case DockerGroup.diskImage: return L("group.docker.disk_image")
        case AIGroup.models: return L("group.ai.models")
        case AIGroup.tooling: return L("group.ai.tooling")
        case AIGroup.records: return L("group.ai.records")
        case AIGroup.residue: return L("group.ai.residue")
        case StartupGroup.session: return L("group.startup.session")
        case StartupGroup.machine: return L("group.startup.machine")
        case StartupGroup.scheduled: return L("group.startup.scheduled")
        case StartupGroup.leftovers: return L("group.startup.leftovers")
        case DiskMapGroup.roots: return L("group.map.roots")
        case UninstallGroup.application: return L("group.uninstall.application")
        case UninstallGroup.shared: return L("group.uninstall.shared")
        case UninstallGroup.system: return L("group.uninstall.system")
        case UninstallGroup.leftovers: return L("group.uninstall.leftovers")
        case SecurityGroup.protection: return L("group.security.protection")
        case SecurityGroup.applications: return L("group.security.applications")
        case SecurityGroup.persistence: return L("group.security.persistence")
        case SecurityGroup.recent: return L("group.security.recent")
        case LargeFileGroup.duplicates: return L("group.large.duplicates")
        case LargeFileGroup.largest: return L("group.large.largest")
        case LargeFileGroup.old: return L("group.large.old")
        case LargeFileGroup.virtualDisks: return L("group.large.virtual_disks")
        case LargeFileGroup.packages: return L("group.large.packages")
        case ProjectGroup.stale: return L("group.project.stale")
        case BrowserGroup.safari: return L("browser.group.safari")
        case BrowserGroup.chrome: return L("browser.group.chrome")
        case BrowserGroup.brave: return L("browser.group.brave")
        case BrowserGroup.edge: return L("browser.group.edge")
        case BrowserGroup.firefox: return L("browser.group.firefox")
        case CacheGroup.notes, JunkGroup.notes, StartupGroup.notes, SecurityGroup.notes,
             AIGroup.notes, LargeFileGroup.notes,
             UninstallGroup.notes, DockerGroup.notes, BrowserGroup.notes, ProjectGroup.notes:
            return L("group.notes")
        case .some(let raw) where !raw.isEmpty: return raw
        default: return L("group.other")
        }
    }

    private static let order: [String] = [
        CacheGroup.xcode,
        CacheGroup.simulator,
        CacheGroup.androidDevices,
        CacheGroup.packageManagers,
        CacheGroup.systemCaches,
        CacheGroup.temporary,
        JunkGroup.trash,
        JunkGroup.deviceBackups,
        JunkGroup.firmware,
        JunkGroup.mail,
        JunkGroup.installers,
        JunkGroup.downloads,
        AIGroup.models,
        AIGroup.tooling,
        AIGroup.records,
        AIGroup.residue,
        ProjectGroup.stale,
        UninstallGroup.application,
        UninstallGroup.shared,
        UninstallGroup.system,
        UninstallGroup.leftovers,
        DockerGroup.images,
        DockerGroup.containers,
        DockerGroup.volumes,
        DockerGroup.buildCache,
        DockerGroup.diskImage,
        StartupGroup.session,
        StartupGroup.machine,
        StartupGroup.scheduled,
        StartupGroup.leftovers,
        SecurityGroup.protection,
        SecurityGroup.applications,
        SecurityGroup.persistence,
        SecurityGroup.recent,
        LargeFileGroup.duplicates,
        LargeFileGroup.largest,
        LargeFileGroup.old,
        LargeFileGroup.virtualDisks,
        LargeFileGroup.packages,
        DiskMapGroup.roots,
        BrowserGroup.safari,
        BrowserGroup.chrome,
        BrowserGroup.brave,
        BrowserGroup.edge,
        BrowserGroup.firefox,
        memoryStatus,
        memoryProcesses,
        ServerGroup.forgotten,
        PermissionGroup.stale,
        PermissionGroup.granted,
        PermissionGroup.denied,
        JunkGroup.notes,
        DockerGroup.notes,
        AIGroup.notes,
        UninstallGroup.notes,
        CacheGroup.notes,
        StartupGroup.notes,
        SecurityGroup.notes,
        LargeFileGroup.notes,
        BrowserGroup.notes,
        ProjectGroup.notes,
    ]

    public static func sortIndex(of id: String?) -> Int {
        guard let id, let index = order.firstIndex(of: id) else { return order.count }
        return index
    }
}
