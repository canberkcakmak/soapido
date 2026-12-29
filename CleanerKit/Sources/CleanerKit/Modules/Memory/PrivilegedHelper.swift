import Foundation
import ServiceManagement
import SoapidoHelperInterface

public enum PrivilegedHelperState: Equatable, Sendable {
    case ready
    case needsApproval
    case notInstalled
    case unavailable
}

extension PrivilegedHelperState {
    /// macOS reports "not found" for a daemon that was never registered.
    init(_ status: SMAppService.Status, isBundled: Bool) {
        switch status {
        case .enabled: self = .ready
        case .requiresApproval: self = .needsApproval
        case .notRegistered, .notFound: self = isBundled ? .notInstalled : .unavailable
        @unknown default: self = .unavailable
        }
    }
}

public enum PrivilegedHelperError: Error, Equatable {
    case unsignedApp
    case noReply
    case connection(String)
}

extension PrivilegedHelperError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsignedApp: return L("memory.helper.unsigned")
        case .noReply: return L("memory.helper.no_reply")
        case .connection(let reason): return L("memory.helper.connection", reason)
        }
    }
}

public protocol PrivilegedHelperControlling: Sendable {
    func state() -> PrivilegedHelperState
    func install() throws -> PrivilegedHelperState
    func openApproval()
    func waitForApproval() async -> Bool
    func purgeMemory() async throws -> Int32
}

public struct PrivilegedHelper: PrivilegedHelperControlling {
    public init() {}

    private var service: SMAppService { .daemon(plistName: PrivilegedHelperIdentity.plistName) }

    public func state() -> PrivilegedHelperState {
        PrivilegedHelperState(service.status, isBundled: Self.isBundled)
    }

    private static var isBundled: Bool {
        let plist = Bundle.main.bundleURL
            .appending(path: "Contents/Library/LaunchDaemons/\(PrivilegedHelperIdentity.plistName)")
        return FileManager.default.fileExists(atPath: plist.path)
    }

    public func install() throws -> PrivilegedHelperState {
        do {
            try service.register()
        } catch {
            let current = state()
            guard current == .needsApproval else { throw error }
            return current
        }
        return state()
    }

    public func openApproval() {
        SMAppService.openSystemSettingsLoginItems()
    }

    public func waitForApproval() async -> Bool {
        for _ in 0..<150 {
            if state() == .ready { return true }
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return false
            }
        }
        return state() == .ready
    }

    public func purgeMemory() async throws -> Int32 {
        guard let team = PrivilegedHelperIdentity.signingTeam() else { throw PrivilegedHelperError.unsignedApp }
        let connection = NSXPCConnection(machServiceName: PrivilegedHelperIdentity.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: PrivilegedHelping.self)
        connection.setCodeSigningRequirement(PrivilegedHelperIdentity.helperRequirement(team: team))
        connection.resume()
        defer { connection.invalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            let reply = SingleReply(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                reply.fail(PrivilegedHelperError.connection(error.localizedDescription))
            }
            guard let helper = proxy as? PrivilegedHelping else {
                reply.fail(PrivilegedHelperError.noReply)
                return
            }
            helper.purgeMemory { status in reply.succeed(status) }
        }
    }
}

/// Guards against a second reply, which would resume the continuation twice and trap.
private final class SingleReply: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int32, Error>?

    init(_ continuation: CheckedContinuation<Int32, Error>) {
        self.continuation = continuation
    }

    func succeed(_ status: Int32) { take()?.resume(returning: status) }
    func fail(_ error: Error) { take()?.resume(throwing: error) }

    private func take() -> CheckedContinuation<Int32, Error>? {
        lock.lock()
        defer { lock.unlock() }
        defer { continuation = nil }
        return continuation
    }
}
