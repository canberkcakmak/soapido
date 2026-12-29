import Darwin
import Foundation

public struct ScheduledJob: Sendable, Equatable {
    public enum Source: String, Sendable, Equatable {
        case userCrontab
        case systemCrontab
        case atQueue
    }

    public let source: Source
    public let line: String
    public let origin: String
    public let firstSeen: Date?

    public init(source: Source, line: String, origin: String, firstSeen: Date?) {
        self.source = source
        self.line = line
        self.origin = origin
        self.firstSeen = firstSeen
    }
}

public struct ScheduledJobInventory: Sendable {
    public struct Failure: Error, Sendable, Equatable {
        public let source: ScheduledJob.Source
        public let detail: String

        public init(source: ScheduledJob.Source, detail: String) {
            self.source = source
            self.detail = detail
        }
    }

    public struct Result: Sendable {
        public let jobs: [ScheduledJob]
        public let failures: [Failure]

        public init(jobs: [ScheduledJob], failures: [Failure]) {
            self.jobs = jobs
            self.failures = failures
        }
    }

    public static let crontabExecutable = URL(fileURLWithPath: "/usr/bin/crontab")

    private let runner: any CommandRunning
    private let systemRoot: URL

    public init(
        runner: any CommandRunning = CommandRunner(),
        systemRoot: URL = URL(fileURLWithPath: "/")
    ) {
        self.runner = runner
        self.systemRoot = systemRoot
    }

    public func scan() -> Result {
        var jobs: [ScheduledJob] = []
        var failures: [Failure] = []

        switch userCrontab() {
        case .success(let lines): jobs.append(contentsOf: lines)
        case .failure(let failure): failures.append(failure)
        }
        jobs.append(contentsOf: systemCrontabs())
        switch atJobs() {
        case .success(let queued): jobs.append(contentsOf: queued)
        case .failure(let failure): failures.append(failure)
        }
        return Result(jobs: jobs, failures: failures)
    }

    /// The crontab spool is readable only by root, so `crontab -l` is the only way.
    private func userCrontab() -> Swift.Result<[ScheduledJob], Failure> {
        let output: CommandOutput
        do {
            output = try runner.run(executable: Self.crontabExecutable, arguments: ["-l"])
        } catch {
            return .failure(Failure(source: .userCrontab, detail: error.localizedDescription))
        }
        guard output.succeeded || Self.saysThereIsNoCrontab(output.standardError) else {
            return .failure(
                Failure(
                    source: .userCrontab,
                    detail: CommandError.failed(
                        executable: Self.crontabExecutable.path,
                        exitCode: output.exitCode,
                        standardError: output.standardError
                    ).localizedDescription
                )
            )
        }
        let text = String(decoding: output.standardOutput, as: UTF8.self)
        return .success(
            Self.jobLines(in: text).map {
                ScheduledJob(
                    source: .userCrontab,
                    line: $0,
                    origin: "crontab -l",
                    firstSeen: nil
                )
            }
        )
    }

    /// Matched on the exit code and the shape of the message, which contains the user name.
    static func saysThereIsNoCrontab(_ standardError: String) -> Bool {
        standardError.lowercased().contains("no crontab for")
    }

    private func systemCrontabs() -> [ScheduledJob] {
        var files = [systemRoot.appendingPathComponent("etc/crontab")]
        let dropIn = systemRoot.appendingPathComponent("etc/cron.d")
        files.append(
            contentsOf: ((try? FileManager.default.contentsOfDirectory(
                at: dropIn,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        )

        return files.flatMap { url -> [ScheduledJob] in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            let created = FileDates.creationDate(of: url)
            return Self.jobLines(in: text).map {
                ScheduledJob(
                    source: .systemCrontab,
                    line: $0,
                    origin: url.path,
                    firstSeen: created
                )
            }
        }
    }

    /// The `at` spool is world-readable, so it is listed directly.
    private func atJobs() -> Swift.Result<[ScheduledJob], Failure> {
        let directory = systemRoot.appendingPathComponent("var/at/jobs")
        guard FileManager.default.fileExists(atPath: directory.path) else { return .success([]) }
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            return .success(
                entries
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    .map {
                        ScheduledJob(
                            source: .atQueue,
                            line: $0.lastPathComponent,
                            origin: $0.path,
                            firstSeen: FileDates.creationDate(of: $0)
                        )
                    }
            )
        } catch {
            return .failure(Failure(source: .atQueue, detail: error.localizedDescription))
        }
    }

    static func jobLines(in text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty, !line.hasPrefix("#") else { return false }
                guard let equals = line.firstIndex(of: "=") else { return true }
                return line[line.startIndex..<equals].contains(" ")
            }
    }
}
