import Foundation

public struct HolderCloser: Sendable {
    private let runner: any CommandRunning
    private let ask: @Sendable ([RunningProcess]) throws -> Void
    private let end: @Sendable ([RunningProcess]) throws -> Void

    public init() {
        self.init(
            runner: CommandRunner(),
            ask: { try MemoryCleaner.terminate($0, grace: nil) },
            end: { try MemoryCleaner.terminate($0) }
        )
    }

    init(
        runner: any CommandRunning,
        ask: @escaping @Sendable ([RunningProcess]) throws -> Void = { _ in },
        end: @escaping @Sendable ([RunningProcess]) throws -> Void = { _ in }
    ) {
        self.runner = runner
        self.ask = ask
        self.end = end
    }

    public func close(_ holder: MemoryHolder) throws {
        switch holder.kind {
        case .simulator(let udid, let deviceSet):
            try run(SimulatorInventory.xcrun, ["simctl", "--set", deviceSet, "shutdown", udid])
        case .androidDevice(let emulator?):
            do {
                try run(emulator.adb, ["-s", emulator.serial, "emu", "kill"])
            } catch {
                CleanerLog.memory.notice("adb could not switch \(emulator.serial, privacy: .public) off: \(error.localizedDescription, privacy: .public)")
                try end(holder.processes)
            }
        case .androidDevice(nil), .agentSession, .buildHelper, .leftover:
            try end(holder.processes)
        case .program:
            try ask(holder.processes)
        case .application, .sharedService, .family:
            assertionFailure("\(holder.kind) is not closed here")
        }
    }

    private func run(_ executable: URL, _ arguments: [String]) throws {
        let output = try runner.run(executable: executable, arguments: arguments)
        guard output.succeeded else {
            throw CommandError.failed(
                executable: executable.path, exitCode: output.exitCode, standardError: output.standardError
            )
        }
    }
}
