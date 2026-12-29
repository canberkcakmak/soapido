import Foundation
import SystemConfiguration

public enum ProblemReport {
    static let processes = ["Soapido", "SoapidoHelper"]

    public static func collect(
        facts: [(label: String, value: String)],
        runner: any CommandRunning = CommandRunner(),
        crashReports: URL = CrashReports.directory,
        now: Date = Date(),
        redaction: ReportRedaction = ReportRedaction()
    ) -> String {
        compose(
            facts: facts,
            logs: Result { try SoapidoLogs.recent(runner: runner) },
            crashes: Result { try CrashReports.recent(in: crashReports, now: now) },
            redaction: redaction
        )
    }

    static func compose(
        facts: [(label: String, value: String)],
        logs: Result<String, any Error>,
        crashes: Result<[String], any Error>,
        redaction: ReportRedaction
    ) -> String {
        var sections = [factLines(facts)]
        let logHeading = "--- Log, last \(SoapidoLogs.hours) hours ---\n"
        switch logs {
        case .success(let text): sections.append(logHeading + (text.isEmpty ? "(empty)" : text))
        case .failure(let error): sections.append(logHeading + notRead(error))
        }
        let crashHeading = "--- Crash reports, last \(CrashReports.days) days ---\n"
        switch crashes {
        case .success(let reports) where reports.isEmpty:
            sections.append(crashHeading + "(none)")
        case .success(let reports):
            for (index, report) in reports.enumerated() {
                sections.append("--- Crash report \(index + 1) of \(reports.count) ---\n" + report)
            }
        case .failure(let error):
            sections.append(crashHeading + notRead(error))
        }
        return redaction.apply(sections.joined(separator: "\n\n"))
    }

    public static func factLines(_ facts: [(label: String, value: String)]) -> String {
        facts.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    private static func notRead(_ error: any Error) -> String {
        CleanerLog.app.error("problem report part not read: \(error.localizedDescription, privacy: .public)")
        return "(not read: \(error.localizedDescription))"
    }
}

public struct ReportRedaction: Sendable {
    let homePath: String
    let names: [String]

    public static let placeholder = "<redacted>"

    public init(homePath: String = NSHomeDirectory(), names: [String] = ReportRedaction.personalNames()) {
        self.homePath = homePath
        self.names = names.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
    }

    public static func personalNames() -> [String] {
        let fullName = NSFullUserName()
        return [NSUserName(), fullName]
            + fullName.split(separator: " ").map(String.init)
            + [SCDynamicStoreCopyComputerName(nil, nil) as String?, SCDynamicStoreCopyLocalHostName(nil) as String?]
                .compactMap { $0 }
    }

    static let machineIdentifierKeys = ["crashReporterKey", "bootSessionUUID", "sleepWakeUUID"]

    public func apply(_ text: String) -> String {
        var result = text.replacingOccurrences(of: homePath, with: "~")
        let identifiers = Self.machineIdentifierKeys.joined(separator: "|")
        result = Self.replacing(#"("(?:"# + identifiers + #")"\s*:\s*)"[^"]*""#, in: result, with: "$1\"\(Self.placeholder)\"")
        result = Self.collapseHomePaths(in: result)
        result = Self.replacing(#"/Users/(?!Shared\b)[^/\s"'<>]+"#, in: result, with: "/Users/\(Self.placeholder)")
        result = Self.replacing(#"/Volumes/[^/\s"'<>]+"#, in: result, with: "/Volumes/\(Self.placeholder)")
        // Whole words only, or a short account name would cut pieces out of other words.
        for name in names {
            let word = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}])"#
            result = Self.replacing(word, in: result, with: Self.placeholder, options: .caseInsensitive)
        }
        return result
    }

    private static func collapseHomePaths(in text: String) -> String {
        let pattern = #"~/((?:Library/)?[^/\s"'<>]+)/[^\s"'<>]+"#
        return replacing(pattern, in: text, with: "~/$1/…")
    }

    private static func replacing(
        _ pattern: String,
        in text: String,
        with template: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        do {
            let expression = try NSRegularExpression(pattern: pattern, options: options)
            let range = NSRange(text.startIndex..., in: text)
            return expression.stringByReplacingMatches(in: text, range: range, withTemplate: template)
        } catch {
            // A pattern that fails to compile traps: an unredacted report must not go out.
            preconditionFailure("redaction pattern does not compile: \(pattern)")
        }
    }
}

/// macOS already writes values logged without `privacy: .public` as `<private>`.
public enum SoapidoLogs {
    public static let hours = 24
    static let lineLimit = 3000

    public static func recent(runner: any CommandRunning = CommandRunner()) throws -> String {
        let processes = ProblemReport.processes.map { "process == \"\($0)\"" }.joined(separator: " OR ")
        let output = try runner.run(
            executable: URL(fileURLWithPath: "/usr/bin/log"),
            arguments: [
                "show", "--last", "\(hours)h", "--style", "compact", "--info",
                "--predicate", "subsystem == \"\(CleanerLog.subsystem)\" AND (\(processes))",
            ]
        )
        guard output.succeeded else {
            throw CommandError.failed(executable: "/usr/bin/log", exitCode: output.exitCode, standardError: output.standardError)
        }
        let lines = String(decoding: output.standardOutput, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(lineLimit).joined(separator: "\n")
            .replacingOccurrences(of: "[\(CleanerLog.subsystem):", with: "[")
    }
}

public enum CrashReports {
    public static let days = 14
    public static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports")

    /// A Mac on which nothing ever crashed may have no folder at all.
    public static func recent(in directory: URL = directory, limit: Int = 3, now: Date = Date()) throws -> [String] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let since = now.addingTimeInterval(-TimeInterval(days) * 24 * 60 * 60)
        let reports = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
            .filter { url in ProblemReport.processes.contains { url.lastPathComponent.hasPrefix($0 + "-") } }
            .compactMap { url -> (url: URL, date: Date)? in
                guard let date = try url.resourceValues(forKeys: Set(keys)).contentModificationDate, date >= since
                else { return nil }
                return (url, date)
            }
            .sorted { $0.date > $1.date }
            .prefix(limit)
        return try reports.map { try String(contentsOf: $0.url, encoding: .utf8) }
    }
}
