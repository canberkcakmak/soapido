import Darwin
import Foundation

public enum StartupSwitchError: Error, Equatable {
    case administratorRequired
    case commandFailed(reason: String)
    case notApplied(expected: LaunchdSwitchState, actual: LaunchdSwitchState)
}

extension StartupSwitchError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .administratorRequired: return L("startup.switch.needs_admin")
        case .commandFailed(let reason): return L("startup.switch.failed", reason)
        case .notApplied: return L("startup.switch.not_applied")
        }
    }
}

public protocol StartupSwitching: Sendable {
    func setOn(_ isOn: Bool, label: String, domain: LaunchdDomain) throws -> LaunchdSwitchState
}

public struct LaunchdStartupSwitch: StartupSwitching {
    /// Absolute path: an app launched from Finder inherits no useful PATH.
    public static let executable = URL(fileURLWithPath: "/bin/launchctl")

    private let runner: any CommandRunning
    private let userID: uid_t
    private let readList: @Sendable () -> LaunchdDisabledList
    private let settleAttempts: Int
    private let settleInterval: TimeInterval

    /// `launchctl` returns before launchd has written its record, so the read-back is retried.
    public init(
        runner: any CommandRunning = CommandRunner(),
        userID: uid_t = getuid(),
        readList: @escaping @Sendable () -> LaunchdDisabledList = { LaunchdDisabledList.read().list },
        settleAttempts: Int = 20,
        settleInterval: TimeInterval = 0.1
    ) {
        self.runner = runner
        self.userID = userID
        self.readList = readList
        self.settleAttempts = max(1, settleAttempts)
        self.settleInterval = settleInterval
    }

    public func setOn(
        _ isOn: Bool,
        label: String,
        domain: LaunchdDomain
    ) throws -> LaunchdSwitchState {
        guard !domain.requiresAdministrator else { throw StartupSwitchError.administratorRequired }

        let output = try runner.run(
            executable: Self.executable,
            arguments: [isOn ? "enable" : "disable", "\(domain.target(userID: userID))/\(label)"]
        )
        guard output.succeeded else {
            throw StartupSwitchError.commandFailed(
                reason: CommandError.failed(
                    executable: Self.executable.path,
                    exitCode: output.exitCode,
                    standardError: output.standardError
                ).localizedDescription
            )
        }

        let expected: LaunchdSwitchState = isOn ? .enabled : .disabled
        var actual = readList().state(of: label, in: domain)
        for _ in 1..<settleAttempts where actual != expected {
            Thread.sleep(forTimeInterval: settleInterval)
            actual = readList().state(of: label, in: domain)
        }
        guard actual == expected else {
            throw StartupSwitchError.notApplied(expected: expected, actual: actual)
        }
        return actual
    }
}
