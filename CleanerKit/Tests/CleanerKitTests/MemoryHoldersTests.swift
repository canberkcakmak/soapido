import XCTest
@testable import CleanerKit

final class MemoryHoldersTests: XCTestCase {
    private func process(
        _ pid: pid_t,
        _ path: String,
        megabytes: Int64?,
        responsible: pid_t? = nil,
        canSignal: Bool = true
    ) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: (path as NSString).lastPathComponent,
            path: path,
            footprintBytes: megabytes.map { $0 * 1_000_000 },
            startTime: TimeInterval(pid),
            canSignal: canSignal,
            responsiblePID: responsible
        )
    }

    private let dockerBackend = "/Applications/Docker.app/Contents/MacOS/com.docker.backend"
    private let dockerDesktop = "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop"
    private let virtualMachine = "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"
    private let copilotServer = "/Applications/GitHub Copilot for Xcode.app/Contents/Applications/GitHub Copilot for Xcode Extension.app/Contents/Resources/copilot-language-server"
    private let chromeRenderer = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/156.0.8078.80/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
    private let chromeClone = "/private/var/folders/4b/x/X/com.google.Chrome.code_sign_clone/code_sign_clone.f8u1iv/Google Chrome.app.bundle/Contents/MacOS/Google Chrome"
    private let python = "/Users/someone/project/.venv/bin/python3.12"
    private let nova = "/Users/someone/Nova/Nova.app/Contents/MacOS/Nova"

    func testAnApplicationIsCountedWithEveryHelperItRuns() throws {
        let holders = MemoryHolders.group([
            process(1, dockerBackend, megabytes: 15_000),
            process(2, dockerDesktop, megabytes: 400),
            process(3, copilotServer, megabytes: 900, responsible: 9),
            process(4, copilotServer, megabytes: 900, responsible: 9),
        ])

        let docker = try XCTUnwrap(holders.first { $0.name == "Docker" })
        XCTAssertEqual(docker.bundlePath, "/Applications/Docker.app")
        XCTAssertEqual(docker.processes.map(\.pid), [1, 2])
        XCTAssertEqual(docker.footprintBytes, 15_400_000_000)

        let copilot = try XCTUnwrap(holders.first { $0.name == "GitHub Copilot for Xcode" })
        XCTAssertEqual(copilot.processes.count, 2)
    }

    func testASystemServiceBelongsToTheApplicationResponsibleForIt() throws {
        let holders = MemoryHolders.group([
            process(1, dockerBackend, megabytes: 15_000),
            process(2, virtualMachine, megabytes: 8_000, responsible: 1),
        ])

        XCTAssertEqual(holders.count, 1)
        XCTAssertEqual(try XCTUnwrap(holders.first).footprintBytes, 23_000_000_000)
    }

    func testAnApplicationRunningFromAnUnnamedPathJoinsItsHelpers() throws {
        let holders = MemoryHolders.group([
            process(10, chromeClone, megabytes: 300),
            process(11, chromeRenderer, megabytes: 200, responsible: 10),
            process(12, chromeRenderer, megabytes: 100, responsible: 10),
        ])

        XCTAssertEqual(holders.count, 1)
        let chrome = try XCTUnwrap(holders.first)
        XCTAssertEqual(chrome.name, "Google Chrome")
        XCTAssertEqual(Set(chrome.processes.map(\.pid)), [10, 11, 12])
    }

    func testACommandLineProgramStandsForItselfWhateverStartedIt() {
        let holders = MemoryHolders.group([
            process(20, nova, megabytes: 600),
            process(21, python, megabytes: 27_000, responsible: 20),
        ])

        XCTAssertEqual(holders.map(\.name), ["Nova", "python3.12"])
        XCTAssertNil(holders.first { $0.name == "python3.12" }?.bundlePath)
    }

    func testAnInterpreterShippedAsAnAppInsideAFrameworkIsNotAnApplication() {
        let frameworkPython = "/opt/homebrew/Cellar/python@3.14/3.14.0/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python"
        XCTAssertNil(ExecutablePath.outermostApplication(frameworkPython))
        XCTAssertEqual(ExecutablePath.outermostApplication(chromeRenderer), "/Applications/Google Chrome.app")
        XCTAssertNil(ExecutablePath.outermostApplication(python))
    }

    func testTheHeaviestComeFirstWithoutThisAppOrWhatCouldNotBeMeasured() {
        let processes = [
            process(30, nova, megabytes: 600),
            process(31, python, megabytes: 27_000),
            process(32, "/usr/sbin/unmeasured", megabytes: nil),
            process(33, dockerBackend, megabytes: 15_000),
        ]

        let heaviest = MemoryHolders.heaviest(processes, excluding: 30, limit: 5)

        XCTAssertEqual(heaviest.map(\.name), ["python3.12", "Docker"])
        XCTAssertEqual(MemoryHolders.heaviest(processes, excluding: 30, limit: 1).map(\.name), ["python3.12"])
    }

    func testAHolderWithAProcessThisUserCannotSignalCannotBeEnded() throws {
        let holders = MemoryHolders.group([
            process(40, dockerBackend, megabytes: 100),
            process(41, dockerDesktop, megabytes: 100, canSignal: false),
        ])

        XCTAssertFalse(try XCTUnwrap(holders.first).canEnd)
    }
}
