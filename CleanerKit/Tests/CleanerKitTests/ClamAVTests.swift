import XCTest
@testable import CleanerKit

final class ClamAVTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("clamav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func stubScanner(printing text: String, exiting code: Int32) throws -> URL {
        let url = root.appendingPathComponent("clamscan")
        let script = "#!/bin/sh\nprintf '%s' \"\(text)\"\nexit \(code)\n"
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: - Whether it is there

    func testAnAbsentScannerIsReportedAsAbsent() {
        XCTAssertEqual(
            ClamAV.availability(candidates: [root.appendingPathComponent("nothing").path]),
            .absent
        )
        XCTAssertNil(ClamAV.locate(in: [root.appendingPathComponent("nothing").path]))
    }

    func testAFileThatCannotBeRunIsNotAScanner() throws {
        let url = root.appendingPathComponent("clamscan")
        try "not a program".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        XCTAssertNil(ClamAV.locate(in: [url.path]))
    }

    func testTheVersionIsKeptAsTheScannerPrintedIt() throws {
        let printed = "ClamAV 1.4.2/27512/Mon Sep 15 09:12:03 2026"
        let scanner = try stubScanner(printing: printed + "\n", exiting: 0)

        XCTAssertEqual(
            ClamAV.availability(candidates: [scanner.path]),
            .installed(executable: scanner, version: printed)
        )
    }

    // MARK: - What was asked

    func testTheCommandIsRecursiveOverTheChosenFoldersAndNothingElse() {
        let folders = [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")]

        XCTAssertEqual(
            ClamAV.arguments(for: folders),
            ["--recursive", "--infected", "--stdout", "/tmp/a", "/tmp/b"]
        )
        XCTAssertEqual(
            ClamAV.commandLine(executable: URL(fileURLWithPath: "/opt/bin/clamscan"), directories: folders),
            "/opt/bin/clamscan --recursive --infected --stdout /tmp/a /tmp/b"
        )
    }

    // MARK: - What came back

    func testTheOutcomeComesFromTheExitCodeAndNothingElse() {
        func outcome(_ code: Int32) -> ClamAVOutcome {
            ClamAVReport(command: "c", output: "o", exitCode: code).outcome
        }

        XCTAssertEqual(outcome(0), .noSignaturesMatched)
        XCTAssertEqual(outcome(1), .signaturesMatched)
        XCTAssertEqual(outcome(2), .failed)
        XCTAssertEqual(outcome(-1), .failed)
    }

    func testTheVocabularyHasNoWordForCleanOrForMalware() {
        XCTAssertEqual(
            ClamAVOutcome.allCases.map(\.rawValue),
            ["noSignaturesMatched", "signaturesMatched", "failed"]
        )
    }

    func testTheOutputIsKeptWordForWord() throws {
        let printed = "/tmp/a/x: Eicar-Test-Signature FOUND\n\n----------- SCAN SUMMARY -----------\n"
        let scanner = try stubScanner(printing: printed, exiting: 1)

        let report = ClamAVScan(executable: scanner, directories: [root]).run()

        XCTAssertEqual(report.output, printed)
        XCTAssertEqual(report.outcome, .signaturesMatched)
        XCTAssertEqual(report.exitCode, 1)
        XCTAssertTrue(report.command.hasPrefix(scanner.path), report.command)
        XCTAssertTrue(report.command.hasSuffix(root.path), report.command)
    }

    func testAScannerThatCouldNotRunIsAFailureAndNotAnEmptyResult() throws {
        let scanner = try stubScanner(printing: "ERROR: Can't open file or directory\n", exiting: 2)

        let report = ClamAVScan(executable: scanner, directories: [root]).run()

        XCTAssertEqual(report.outcome, .failed)
        XCTAssertFalse(report.output.isEmpty)
    }

    func testAScanCanBeStoppedAndStillReportsWhatHappened() throws {
        let scanner = try stubScanner(printing: "", exiting: 0)
        let scan = ClamAVScan(executable: scanner, directories: [root])

        scan.cancel()
        let report = scan.run()

        XCTAssertNotEqual(report.outcome, .signaturesMatched)
    }

    func testAScannerThatCannotBeLaunchedSaysSoWhereTheOutputGoes() {
        let missing = root.appendingPathComponent("gone")

        let report = ClamAVScan(executable: missing, directories: [root]).run()

        XCTAssertEqual(report.outcome, .failed)
        XCTAssertFalse(report.output.isEmpty)
    }
}
