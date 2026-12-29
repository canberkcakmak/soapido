import XCTest
@testable import CleanerKit

final class LaunchdJobTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("launchd-job-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ contents: String, as name: String = "job.plist") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func plist(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(body)</dict></plist>
        """
    }

    func testAJobCarriesItsLabelCommandAndTrigger() throws {
        let url = try write(Self.plist("""
        <key>Label</key><string>com.example.agent</string>
        <key>ProgramArguments</key><array><string>/bin/bash</string><string>/tmp/run.sh</string></array>
        <key>RunAtLoad</key><true/>
        """))

        let job = try XCTUnwrap(try? LaunchdJob.read(at: url, domain: .gui).get())

        XCTAssertEqual(job.label, "com.example.agent")
        XCTAssertEqual(job.command, ["/bin/bash", "/tmp/run.sh"])
        XCTAssertEqual(job.triggers, [.atLoad])
        XCTAssertFalse(job.declaresNothing)
    }

    func testProgramWinsOverTheFirstArgument() {
        let command = LaunchdJob.command(from: [
            "Program": "/usr/local/bin/tool",
            "ProgramArguments": ["tool", "--serve"],
        ])

        XCTAssertEqual(command, ["/usr/local/bin/tool", "--serve"])
    }

    func testAnEmptyDictionaryDeclaresNothing() throws {
        let url = try write(Self.plist(""))

        let job = try XCTUnwrap(try? LaunchdJob.read(at: url, domain: .gui).get())

        XCTAssertNil(job.label)
        XCTAssertTrue(job.command.isEmpty)
        XCTAssertTrue(job.declaresNothing)
    }

    func testADamagedFileIsReportedAsNotAPropertyListRatherThanMissing() throws {
        let url = try write("this is not a property list")

        guard case .failure(let failure) = LaunchdJob.read(at: url, domain: .gui) else {
            return XCTFail("expected a parse failure")
        }
        XCTAssertEqual(failure, .notAPropertyList)
    }

    func testAMissingFileIsUnreadableWithItsErrno() {
        let url = directory.appendingPathComponent("absent.plist")

        guard case .failure(let failure) = LaunchdJob.read(at: url, domain: .gui) else {
            return XCTFail("expected a parse failure")
        }
        XCTAssertEqual(failure, .unreadable(errnoValue: ENOENT))
    }

    func testKeepAliveCountsWhetherItIsAFlagOrADictionary() {
        XCTAssertEqual(LaunchdJob.triggers(from: ["KeepAlive": true]), [.keptAlive])
        XCTAssertEqual(
            LaunchdJob.triggers(from: ["KeepAlive": ["SuccessfulExit": false]]),
            [.keptAlive]
        )
    }

    func testAJobWithNoTriggerIsOnDemand() {
        XCTAssertEqual(LaunchdJob.triggers(from: ["Label": "com.example"]), [.onDemand])
    }

    func testTheCalendarAndIntervalTriggersAreBothRead() {
        let triggers = LaunchdJob.triggers(from: [
            "StartCalendarInterval": ["Hour": 4, "Minute": 17],
            "StartInterval": 3600,
        ])

        XCTAssertEqual(triggers, [.calendar, .interval(seconds: 3600)])
    }
}
