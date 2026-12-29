import Foundation

public struct DockerDaemon: Sendable, Equatable {
    public let apiVersion: String?

    public init(apiVersion: String?) {
        self.apiVersion = apiVersion
    }
}

public struct DockerImageConfiguration: Sendable, Equatable, Decodable {
    public let declaredVolumeDestinations: [String]

    enum CodingKeys: String, CodingKey {
        case config = "Config"
    }

    private struct RawConfig: Decodable {
        let volumes: [String: AnyIgnored]?

        enum CodingKeys: String, CodingKey {
            case volumes = "Volumes"
        }
    }

    private struct AnyIgnored: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let config = try container.decodeIfPresent(RawConfig.self, forKey: .config)
        declaredVolumeDestinations = (config?.volumes?.keys).map { Array($0).sorted() } ?? []
    }

    public init(declaredVolumeDestinations: [String]) {
        self.declaredVolumeDestinations = declaredVolumeDestinations
    }
}

public enum DockerAPIError: Error, Equatable {
    case notJSON(path: String, detail: String)
}

extension DockerAPIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notJSON(let path, let detail): return L("docker.error.not_json", path, detail)
        }
    }
}

public struct DockerAPI: Sendable {
    private let transport: any DockerTransport
    private let apiVersion: String?

    public init(transport: any DockerTransport, apiVersion: String? = nil) {
        self.transport = transport
        self.apiVersion = apiVersion
    }

    public func speaking(_ daemon: DockerDaemon) -> DockerAPI {
        DockerAPI(transport: transport, apiVersion: daemon.apiVersion)
    }

    public func ping() throws -> DockerDaemon {
        let response = try transport.get("/_ping")
        guard response.isSuccessful else {
            throw DockerTransportError.refused(
                status: response.status,
                message: String(decoding: response.body, as: UTF8.self)
            )
        }
        return DockerDaemon(apiVersion: response.header("Api-Version"))
    }

    public func diskUsage() throws -> DockerDiskUsage {
        try decode(DockerDiskUsage.self, from: "/system/df")
    }

    /// The volumes an image declares are the only local evidence of what an anonymous volume holds.
    public func configuration(ofImage id: String) throws -> DockerImageConfiguration {
        try decode(DockerImageConfiguration.self, from: "/images/\(Self.escape(id))/json")
    }

    public func containers(mountingVolume name: String) throws -> [DockerContainerUsage] {
        let filters = String(decoding: try JSONEncoder().encode(["volume": [name]]), as: UTF8.self)
        return try decode(
            [DockerContainerUsage].self,
            from: "/containers/json?all=1&filters=\(Self.escape(filters))"
        )
    }

    public func info() throws -> DockerInfo {
        try decode(DockerInfo.self, from: "/info")
    }

    public func runningContainers() throws -> [DockerContainerUsage] {
        try decode([DockerContainerUsage].self, from: "/containers/json")
    }

    /// `one-shot` skips the second sample, which takes a second.
    public func memoryStats(ofContainer id: String) throws -> DockerContainerMemory {
        try decode(DockerContainerMemory.self, from: "/containers/\(Self.escape(id))/stats?stream=false&one-shot=true")
    }

    private func decode<T: Decodable>(_ type: T.Type, from path: String) throws -> T {
        let response = try transport.get(versioned(path))
        guard response.isSuccessful else {
            throw DockerTransportError.refused(
                status: response.status,
                message: Self.message(from: response.body)
            )
        }
        do {
            return try JSONDecoder().decode(type, from: response.body)
        } catch {
            throw DockerAPIError.notJSON(path: path, detail: error.localizedDescription)
        }
    }

    private func versioned(_ path: String) -> String {
        guard let apiVersion, !apiVersion.isEmpty else { return path }
        return "/v\(apiVersion)\(path)"
    }

    static func escape(_ component: String) -> String {
        component.addingPercentEncoding(
            withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz"
                + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~:")
        ) ?? component
    }

    private static func message(from body: Data) -> String {
        let text = String(decoding: body, as: UTF8.self)
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let message = object["message"] as? String
        else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return message
    }
}
