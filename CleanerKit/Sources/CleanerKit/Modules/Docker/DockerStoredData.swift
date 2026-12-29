import Foundation

public enum DockerStoredData: Sendable, Equatable {
    case mysql
    case postgresql
    case mongodb
    case sqlServer
    case other(String)
    case unknown

    public var isDatabase: Bool {
        switch self {
        case .mysql, .postgresql, .mongodb, .sqlServer: return true
        case .other, .unknown: return false
        }
    }

    public var label: String {
        switch self {
        case .mysql: return L("docker.engine.mysql")
        case .postgresql: return L("docker.engine.postgresql")
        case .mongodb: return L("docker.engine.mongodb")
        case .sqlServer: return L("docker.engine.sqlserver")
        case .other(let path): return path
        case .unknown: return L("docker.engine.unknown")
        }
    }

    private static let directories: [(path: String, data: DockerStoredData)] = [
        ("/var/lib/mysql", .mysql),
        ("/bitnami/mysql", .mysql),
        ("/bitnami/mariadb", .mysql),
        ("/var/lib/postgresql", .postgresql),
        ("/bitnami/postgresql", .postgresql),
        ("/home/postgres/pgdata", .postgresql),
        ("/var/lib/mongodb", .mongodb),
        ("/data/db", .mongodb),
        ("/data/configdb", .mongodb),
        ("/var/opt/mssql", .sqlServer),
    ]

    public static func atDestination(_ destination: String) -> DockerStoredData {
        let path = destination.hasSuffix("/") && destination.count > 1
            ? String(destination.dropLast())
            : destination
        guard !path.isEmpty else { return .unknown }
        for entry in directories where path == entry.path || path.hasPrefix(entry.path + "/") {
            return entry.data
        }
        return .other(path)
    }
}
