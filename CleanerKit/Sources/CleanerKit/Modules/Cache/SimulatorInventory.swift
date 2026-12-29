import Foundation

public struct SimulatorDevice: Sendable, Equatable, Identifiable {
    public let udid: String
    public let name: String
    public let runtimeIdentifier: String
    public let state: String
    public let isAvailable: Bool
    public let dataPath: URL?
    public let lastBootedAt: Date?

    public var id: String { udid }
    public var hasEverBooted: Bool { lastBootedAt != nil }
    public var isBooted: Bool { state.caseInsensitiveCompare("Booted") == .orderedSame }

    var lastUsedAt: Date? {
        lastBootedAt ?? dataPath.flatMap {
            FileDates.modificationDate(of: $0.deletingLastPathComponent().appendingPathComponent("device.plist"))
        }
    }
}

public struct SimulatorRuntime: Sendable, Equatable, Identifiable {
    public let identifier: String
    public let runtimeIdentifier: String
    public let platformIdentifier: String
    public let version: String
    public let build: String
    public let state: String
    public let isDeletable: Bool
    public let sizeBytes: Int64?
    public let assetPath: URL?
    public let lastUsedAt: Date?

    public var id: String { identifier }

    public var displayName: String {
        "\(Self.platformName(from: platformIdentifier)) \(version)"
    }

    public var isBackedByMobileAsset: Bool {
        guard let assetPath else { return false }
        return assetPath.path.hasPrefix("/System/Library/AssetsV2/")
    }

    static func platformName(from platformIdentifier: String) -> String {
        switch platformIdentifier {
        case "com.apple.platform.iphonesimulator": return "iOS"
        case "com.apple.platform.appletvsimulator": return "tvOS"
        case "com.apple.platform.watchsimulator": return "watchOS"
        case "com.apple.platform.xrsimulator": return "visionOS"
        default: return platformIdentifier
        }
    }
}

public struct SimulatorDeviceSet: Sendable, Equatable {
    public let id: String
    public let title: String
    /// `nil` is the default set, which `simctl` addresses without `--set`.
    public let path: URL?

    public init(id: String, title: String, path: URL?) {
        self.id = id
        self.title = title
        self.path = path
    }

    var arguments: [String] {
        guard let path else { return [] }
        return ["--set", path.path]
    }

    public static var `default`: SimulatorDeviceSet {
        SimulatorDeviceSet(
            id: "default",
            title: L("simulator.set.default"),
            path: nil
        )
    }

    public static func previews(userDataDirectory: URL) -> SimulatorDeviceSet {
        SimulatorDeviceSet(
            id: "previews",
            title: L("simulator.set.previews"),
            path: userDataDirectory.appendingPathComponent("Previews/Simulator Devices")
        )
    }

    public static func interfaceBuilder(userDataDirectory: URL) -> SimulatorDeviceSet {
        SimulatorDeviceSet(
            id: "ib-support",
            title: L("simulator.set.ib"),
            path: userDataDirectory.appendingPathComponent("IB Support/Simulator Devices")
        )
    }
}

public enum SimulatorInventoryError: Error {
    case toolUnavailable
    case commandFailed(String)
    case malformedOutput(String)
}

extension SimulatorInventoryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .toolUnavailable:
            return L("error.simulator.tool_unavailable")
        case .commandFailed(let detail):
            return L("error.simulator.command_failed", detail)
        case .malformedOutput(let detail):
            return L("error.simulator.malformed", detail)
        }
    }
}

/// Reads simulator state through `simctl` only.
public struct SimulatorInventory: Sendable {
    static let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")

    private let runner: any CommandRunning

    public init(runner: any CommandRunning = CommandRunner()) {
        self.runner = runner
    }

    public func isAvailable() -> Bool {
        guard let output = try? runner.run(
            executable: URL(fileURLWithPath: "/usr/bin/xcode-select"),
            arguments: ["-p"]
        ) else { return false }
        guard output.succeeded else { return false }
        let path = String(decoding: output.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path + "/usr/bin/simctl")
    }

    public func devices(in set: SimulatorDeviceSet = .default) throws -> [SimulatorDevice] {
        let data = try json(arguments: set.arguments + ["list", "devices", "-j"])
        return try Self.decodeDevices(from: data)
    }

    public func runtimes() throws -> [SimulatorRuntime] {
        let data = try json(arguments: ["runtime", "list", "-j"])
        return try Self.decodeRuntimes(from: data)
    }

    private func json(arguments: [String]) throws -> Data {
        let output: CommandOutput
        do {
            output = try runner.run(executable: Self.xcrun, arguments: ["simctl"] + arguments)
        } catch {
            throw SimulatorInventoryError.commandFailed(error.localizedDescription)
        }
        guard output.succeeded else {
            throw SimulatorInventoryError.commandFailed(
                output.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return output.standardOutput
    }

    // MARK: - Decoding

    private struct DeviceListPayload: Decodable {
        let devices: [String: [RawDevice]]
    }

    private struct RawDevice: Decodable {
        let udid: String
        let name: String
        let state: String
        let isAvailable: Bool?
        let dataPath: String?
        let lastBootedAt: String?
    }

    private struct RawRuntime: Decodable {
        let identifier: String
        let runtimeIdentifier: String?
        let platformIdentifier: String?
        let version: String?
        let build: String?
        let state: String?
        let deletable: Bool?
        let sizeBytes: Int64?
        let path: String?
        let lastUsedAt: String?
    }

    static func decodeDevices(from data: Data) throws -> [SimulatorDevice] {
        let payload: DeviceListPayload
        do {
            payload = try JSONDecoder().decode(DeviceListPayload.self, from: data)
        } catch {
            throw SimulatorInventoryError.malformedOutput(error.localizedDescription)
        }

        return payload.devices
            .sorted { $0.key < $1.key }
            .flatMap { runtimeIdentifier, devices in
                devices.map { raw in
                    SimulatorDevice(
                        udid: raw.udid,
                        name: raw.name,
                        runtimeIdentifier: runtimeIdentifier,
                        state: raw.state,
                        isAvailable: raw.isAvailable ?? false,
                        dataPath: raw.dataPath.map { URL(fileURLWithPath: $0) },
                        lastBootedAt: raw.lastBootedAt.flatMap(Self.date)
                    )
                }
            }
    }

    static func decodeRuntimes(from data: Data) throws -> [SimulatorRuntime] {
        let payload: [String: RawRuntime]
        do {
            payload = try JSONDecoder().decode([String: RawRuntime].self, from: data)
        } catch {
            throw SimulatorInventoryError.malformedOutput(error.localizedDescription)
        }

        return payload
            .sorted { $0.key < $1.key }
            .map { key, raw in
                SimulatorRuntime(
                    identifier: raw.identifier.isEmpty ? key : raw.identifier,
                    runtimeIdentifier: raw.runtimeIdentifier ?? "",
                    platformIdentifier: raw.platformIdentifier ?? "",
                    version: raw.version ?? "",
                    build: raw.build ?? "",
                    state: raw.state ?? "",
                    isDeletable: raw.deletable ?? false,
                    sizeBytes: raw.sizeBytes,
                    assetPath: raw.path.map { URL(fileURLWithPath: $0) },
                    lastUsedAt: raw.lastUsedAt.flatMap(Self.date)
                )
            }
    }

    /// `simctl` timestamps carry no fractional seconds; a formatter that expects them returns nil.
    private static func date(from text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }
}
