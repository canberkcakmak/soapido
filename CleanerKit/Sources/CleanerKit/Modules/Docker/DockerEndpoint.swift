import Foundation

public struct DockerEndpoint: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case environment
        case context(String)
        case conventional
    }

    public let socketPath: String
    public let source: Source

    public init(socketPath: String, source: Source) {
        self.socketPath = socketPath
        self.source = source
    }
}

public enum DockerEndpointError: Error, Equatable {
    case unsupportedHost(String)
}

extension DockerEndpointError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedHost(let host): return L("docker.error.unsupported_host", host)
        }
    }
}

public struct DockerEndpointResolver: Sendable {
    public static let conventionalSocketPath = "/var/run/docker.sock"
    private static let unixScheme = "unix://"

    private let home: URL
    private let environment: [String: String]

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.home = home
        self.environment = environment
    }

    public func resolve() throws -> DockerEndpoint {
        if let host = environment["DOCKER_HOST"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !host.isEmpty {
            guard let path = Self.socketPath(fromHost: host) else {
                throw DockerEndpointError.unsupportedHost(host)
            }
            return DockerEndpoint(socketPath: path, source: .environment)
        }

        guard let name = currentContextName() else {
            return DockerEndpoint(socketPath: Self.conventionalSocketPath, source: .conventional)
        }
        guard let host = contextHost(named: name) else {
            return DockerEndpoint(socketPath: Self.conventionalSocketPath, source: .conventional)
        }
        guard let path = Self.socketPath(fromHost: host) else {
            throw DockerEndpointError.unsupportedHost(host)
        }
        return DockerEndpoint(socketPath: path, source: .context(name))
    }

    static func socketPath(fromHost host: String) -> String? {
        guard host.hasPrefix(unixScheme) else { return nil }
        let path = String(host.dropFirst(unixScheme.count))
        return path.isEmpty ? nil : path
    }

    private var configURL: URL {
        home.appendingPathComponent(".docker/config.json")
    }

    private var contextsDirectory: URL {
        home.appendingPathComponent(".docker/contexts/meta")
    }

    private func currentContextName() -> String? {
        guard let object = Self.object(at: configURL),
              let name = object["currentContext"] as? String,
              !name.isEmpty,
              name != "default"
        else { return nil }
        return name
    }

    private func contextHost(named name: String) -> String? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: contextsDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }

        for entry in entries.sorted(by: { $0.path < $1.path }) {
            let meta = entry.appendingPathComponent("meta.json")
            guard let object = Self.object(at: meta),
                  object["Name"] as? String == name,
                  let endpoints = object["Endpoints"] as? [String: Any],
                  let docker = endpoints["docker"] as? [String: Any],
                  let host = docker["Host"] as? String
            else { continue }
            return host
        }
        return nil
    }

    private static func object(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
