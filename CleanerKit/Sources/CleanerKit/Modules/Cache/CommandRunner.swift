import Foundation

public struct CommandOutput: Sendable, Equatable {
    public let standardOutput: Data
    public let standardError: String
    public let exitCode: Int32

    public init(standardOutput: Data, standardError: String, exitCode: Int32) {
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.exitCode = exitCode
    }

    public var succeeded: Bool { exitCode == 0 }
}

public enum CommandError: Error {
    case launchFailed(executable: String, underlying: String)
    case failed(executable: String, exitCode: Int32, standardError: String)
}

extension CommandError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .launchFailed(let executable, let underlying):
            return L("error.command.launch_failed", executable, underlying)
        case .failed(let executable, let exitCode, let standardError):
            let detail = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? L("error.command.failed", executable, exitCode)
                : L("error.command.failed_detail", executable, exitCode, detail)
        }
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: URL, arguments: [String]) throws -> CommandOutput
}

public struct CommandRunner: CommandRunning {
    private let timeLimit: TimeInterval?

    public init(timeLimit: TimeInterval? = nil) {
        self.timeLimit = timeLimit
    }

    public func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        let outPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errorPipe

        let collector = OutputCollector()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.appendOutput(handle.availableData)
        }
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.appendError(handle.availableData)
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            throw CommandError.launchFailed(
                executable: executable.path,
                underlying: error.localizedDescription
            )
        }

        let pid = process.processIdentifier
        let overdue = DispatchWorkItem { kill(pid, SIGTERM) }
        if let timeLimit {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit, execute: overdue)
        }
        process.waitUntilExit()
        overdue.cancel()

        // The handler stops at EOF, but the last chunk can still be in the pipe when the child exits.
        outPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        collector.appendOutput(outPipe.fileHandleForReading.readDataToEndOfFile())
        collector.appendError(errorPipe.fileHandleForReading.readDataToEndOfFile())

        return CommandOutput(
            standardOutput: collector.output,
            standardError: String(decoding: collector.error, as: UTF8.self),
            exitCode: process.terminationStatus
        )
    }
}

/// The handlers run on separate queues, so the buffers need a lock.
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var outputBuffer = Data()
    private var errorBuffer = Data()

    func appendOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        outputBuffer.append(data)
    }

    func appendError(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        errorBuffer.append(data)
    }

    var output: Data {
        lock.lock()
        defer { lock.unlock() }
        return outputBuffer
    }

    var error: Data {
        lock.lock()
        defer { lock.unlock() }
        return errorBuffer
    }
}
