import Foundation
import os
import SoapidoHelperInterface

private let log = Logger(subsystem: PrivilegedHelperIdentity.appIdentifier, category: "helper")

private final class HelperService: NSObject, PrivilegedHelping {
    func purgeMemory(reply: @escaping (Int32) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/purge")
        do {
            try process.run()
            process.waitUntilExit()
            reply(process.terminationStatus)
        } catch {
            log.error("purge could not start: \(error.localizedDescription, privacy: .public)")
            reply(-1)
        }
    }
}

/// Exits once nobody is connected, so no root process stays running.
private final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let requirement: String
    private var openConnections = 0
    private let idleExit: DispatchTimeInterval = .seconds(10)

    init(requirement: String) {
        self.requirement = requirement
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: PrivilegedHelping.self)
        connection.exportedObject = HelperService()
        connection.invalidationHandler = { [weak self] in
            DispatchQueue.main.async { self?.connectionEnded() }
        }
        DispatchQueue.main.async { self.openConnections += 1 }
        connection.resume()
        return true
    }

    private func connectionEnded() {
        openConnections -= 1
        guard openConnections == 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + idleExit) { [weak self] in
            if self?.openConnections == 0 { exit(0) }
        }
    }
}

guard let team = PrivilegedHelperIdentity.signingTeam() else {
    log.error("the helper carries no team signature; it trusts nobody and exits")
    exit(1)
}
private let delegate = ListenerDelegate(requirement: PrivilegedHelperIdentity.clientRequirement(team: team))
private let listener = NSXPCListener(machServiceName: PrivilegedHelperIdentity.machServiceName)
listener.delegate = delegate
listener.resume()
dispatchMain()
