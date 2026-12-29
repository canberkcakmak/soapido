@testable import CleanerKit
import XCTest

final class ProblemReportTests: XCTestCase {
    private let redaction = ReportRedaction(
        homePath: "/Users/ayse",
        names: ["ayse", "Ayşe Yılmaz", "Ayşe", "Yılmaz", "Ayşe's MacBook Pro", "Ayses-MacBook-Pro", "Al"]
    )

    func testFoldersUnderHomeKeepOnlyTheirFirstName() {
        let text = "failed at /Users/ayse/Projects/client-x/build/app.o and /Users/ayse/Documents"
        XCTAssertEqual(redaction.apply(text), "failed at ~/Projects/… and ~/Documents")
    }

    func testLibraryKeepsOneMoreLevel() {
        XCTAssertEqual(
            redaction.apply("/Users/ayse/Library/Caches/com.example.secret/blob"),
            "~/Library/Caches/…"
        )
    }

    func testOtherAccountsAndVolumesLoseTheirNames() {
        XCTAssertEqual(
            redaction.apply("/Users/mehmet/x /Users/Shared/y /Volumes/Yedek Disk"),
            "/Users/<redacted>/x /Users/Shared/y /Volumes/<redacted> Disk"
        )
    }

    func testThePersonAndTheComputerAreNamedNowhere() {
        let text = "Computer: Ayşe's MacBook Pro (Ayses-MacBook-Pro.local), signed by Ayşe Yılmaz, user ayse"
        let redacted = redaction.apply(text)
        for name in ["Ayşe", "Yılmaz", "ayse", "Ayses"] {
            XCTAssertFalse(redacted.localizedCaseInsensitiveContains(name), "\(name) is still in: \(redacted)")
        }
    }

    func testVeryShortNamesAreLeftAlone() {
        XCTAssertEqual(redaction.apply("Always"), "Always")
    }

    func testANameIsTakenOutAsAWordNotFromInsideOtherWords() {
        let short = ReportRedaction(homePath: "/Users/mac", names: ["mac"])
        XCTAssertEqual(
            short.apply("macOS 27 on Mac16,5, signed in as mac, folder mac_backup"),
            "macOS 27 on Mac16,5, signed in as <redacted>, folder <redacted>_backup"
        )
    }

    func testMachineIdentifiersInACrashReportAreRedacted() {
        let text = #"{"crashReporterKey" : "8C1E-77AA", "sleepWakeUUID":"F00D", "uuid" : "4C4C-1234"}"#
        XCTAssertEqual(
            redaction.apply(text),
            #"{"crashReporterKey" : "<redacted>", "sleepWakeUUID":"<redacted>", "uuid" : "4C4C-1234"}"#
        )
    }

    func testTheReportHoldsTheFactsTheLogAndEachCrash() {
        let report = ProblemReport.compose(
            facts: [("Version", "1.1.8 (195)"), ("Home", "/Users/ayse")],
            logs: .success("line one"),
            crashes: .success(["crash a", "crash b"]),
            redaction: redaction
        )
        XCTAssertTrue(report.hasPrefix("Version: 1.1.8 (195)\nHome: ~\n\n--- Log, last 24 hours ---\nline one"))
        XCTAssertTrue(report.contains("--- Crash report 1 of 2 ---\ncrash a"))
        XCTAssertTrue(report.contains("--- Crash report 2 of 2 ---\ncrash b"))
    }

    func testAPartThatCouldNotBeReadIsSaidInItsPlace() {
        let report = ProblemReport.compose(
            facts: [],
            logs: .failure(CommandError.failed(executable: "/usr/bin/log", exitCode: 64, standardError: "denied")),
            crashes: .success([]),
            redaction: redaction
        )
        XCTAssertTrue(report.contains("--- Log, last 24 hours ---\n(not read: "), report)
        XCTAssertTrue(report.hasSuffix("--- Crash reports, last 14 days ---\n(none)"), report)
    }

    func testAMacWithNoCrashFolderHasNoCrashes() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-reports-\(UUID().uuidString)")
        XCTAssertEqual(try CrashReports.recent(in: missing), [])
    }

    func testCollectingReadsTheLogAndRedactsTheWhole() {
        let runner = RecordingRunner(output: "Soapido[1:2] [com.canberkcakmak.soapido:memory] quit Chrome at /Users/ayse/Projects/secret/app")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-reports-\(UUID().uuidString)")

        let report = ProblemReport.collect(
            facts: [("Soapido", "1.1.8 (195)")], runner: runner, crashReports: missing, redaction: redaction
        )

        XCTAssertTrue(report.contains("Soapido[1:2] [memory] quit Chrome at ~/Projects/…"), report)
        XCTAssertFalse(report.contains("secret"))
    }

    func testOnlyRecentReportsOfTheAppAndItsHelperAreTaken() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("reports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        func write(_ name: String, daysAgo: Double) throws {
            let url = directory.appendingPathComponent(name)
            try name.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path
            )
        }
        try write("Soapido-2026-11-06.ips", daysAgo: 1)
        try write("SoapidoHelper-2026-11-05.ips", daysAgo: 2)
        try write("Soapido-2026-10-01.ips", daysAgo: 37)
        try write("Safari-2026-11-06.ips", daysAgo: 1)

        let reports = try CrashReports.recent(in: directory, now: now)

        XCTAssertEqual(reports, ["Soapido-2026-11-06.ips", "SoapidoHelper-2026-11-05.ips"])
    }

    func testTheLogIsAskedForTheAppsOwnProcessesAndTrimmedToItsNewestLines() throws {
        let runner = RecordingRunner(output: (1...3100).map { "line \($0)" }.joined(separator: "\n"))

        let logs = try SoapidoLogs.recent(runner: runner)

        let predicate = try XCTUnwrap(runner.arguments.last)
        XCTAssertEqual(
            predicate,
            #"subsystem == "com.canberkcakmak.soapido" AND (process == "Soapido" OR process == "SoapidoHelper")"#
        )
        XCTAssertTrue(logs.hasPrefix("line 101\n"))
        XCTAssertTrue(logs.hasSuffix("line 3100"))
    }
}

private final class RecordingRunner: CommandRunning, @unchecked Sendable {
    let output: String
    private(set) var arguments: [String] = []

    init(output: String) {
        self.output = output
    }

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        self.arguments = arguments
        return CommandOutput(standardOutput: Data(output.utf8), standardError: "", exitCode: 0)
    }
}
