import Foundation

public enum ClamAVAvailability: Sendable, Equatable {
    case installed(executable: URL, version: String)
    case absent
}

public enum ClamAVOutcome: String, Sendable, Equatable, CaseIterable {
    case noSignaturesMatched
    case signaturesMatched
    case failed
}

public struct ClamAVReport: Sendable, Equatable {
    public let command: String
    public let output: String
    public let exitCode: Int32
    public let outcome: ClamAVOutcome

    public init(command: String, output: String, exitCode: Int32) {
        self.command = command
        self.output = output
        self.exitCode = exitCode
        switch exitCode {
        case 0: outcome = .noSignaturesMatched
        case 1: outcome = .signaturesMatched
        default: outcome = .failed
        }
    }
}

public enum ClamAV {
    public static let executableCandidates = [
        "/opt/homebrew/bin/clamscan",
        "/usr/local/bin/clamscan",
        "/opt/local/bin/clamscan",
        "/usr/bin/clamscan",
    ]

    public static let installCommand = "brew install clamav"
    public static let databaseCommand = "freshclam"

    public static func locate(in candidates: [String] = executableCandidates) -> URL? {
        candidates
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    public static func availability(
        runner: any CommandRunning = CommandRunner(),
        candidates: [String] = executableCandidates
    ) -> ClamAVAvailability {
        guard let executable = locate(in: candidates) else { return .absent }
        guard let output = try? runner.run(executable: executable, arguments: ["--version"]) else {
            return .absent
        }
        let version = String(decoding: output.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return .installed(executable: executable, version: version)
    }

    public static func arguments(for directories: [URL]) -> [String] {
        ["--recursive", "--infected", "--stdout"] + directories.map(\.path)
    }

    public static func commandLine(executable: URL, directories: [URL]) -> String {
        ([executable.path] + arguments(for: directories)).joined(separator: " ")
    }
}

public final class ClamAVScan: @unchecked Sendable {
    public let command: String
    private let process = Process()
    private let lock = NSLock()
    private var isCancelled = false

    public init(executable: URL, directories: [URL]) {
        command = ClamAV.commandLine(executable: executable, directories: directories)
        process.executableURL = executable
        process.arguments = ClamAV.arguments(for: directories)
    }

    public func run() -> ClamAVReport {
        let outPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errorPipe

        let collector = OutputBuffer()
        for pipe in [outPipe, errorPipe] {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                collector.append(handle.availableData)
            }
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            return ClamAVReport(
                command: command,
                output: error.localizedDescription,
                exitCode: -1
            )
        }

        lock.lock()
        let cancelledDuringLaunch = isCancelled
        lock.unlock()
        if cancelledDuringLaunch { process.terminate() }

        process.waitUntilExit()

        for pipe in [outPipe, errorPipe] {
            pipe.fileHandleForReading.readabilityHandler = nil
            collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
        }

        return ClamAVReport(
            command: command,
            output: collector.text,
            exitCode: process.terminationStatus
        )
    }

    public func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
        if process.isRunning { process.terminate() }
    }
}

/// The pipes are read on separate queues, so the buffers need a lock.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        data.append(chunk)
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
