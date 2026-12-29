import Darwin
import Foundation

public enum RemovalMethod: Sendable, Equatable {
    case trash
    case permanent
    case finderTrash
    case command(RemovalCommand)
    case docker(DockerCall)
    case calls([CallTarget])
    case signal(pid: pid_t, startTime: TimeInterval)
    case startupSwitch(label: String, domain: LaunchdDomain, isOn: Bool)
    case notRemovable(reason: String)
}

extension RemovalMethod {
    public var notRemovableReason: String? {
        guard case .notRemovable(let reason) = self else { return nil }
        return reason
    }
}
