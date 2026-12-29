import XCTest
@testable import CleanerKit

private final class CallSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var calls: [String] { lock.withLock { recorded } }
    func note(_ call: String) { lock.withLock { recorded.append(call) } }
}

private struct StubCommands: CommandRunning {
    let spy: CallSpy
    let exitCode: Int32
    let standardError: String

    func run(executable: URL, arguments: [String]) throws -> CommandOutput {
        spy.note(([executable.path] + arguments).joined(separator: " "))
        return CommandOutput(
            standardOutput: Data(),
            standardError: standardError,
            exitCode: exitCode
        )
    }
}

private struct StubDocker: DockerTransport {
    let spy: CallSpy
    let response: DockerResponse

    func get(_ path: String) throws -> DockerResponse { response }
    func send(_ verb: DockerCall.Verb, _ path: String) throws -> DockerResponse {
        spy.note("\(verb.rawValue) \(path)")
        return response
    }
}

final class RemovalCallRunnerTests: XCTestCase {
    private let command = RemovalCommand(
        executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
        arguments: ["simctl", "runtime", "delete", "iOS-18-6"]
    )

    func testACommandIsRunWithItsArgumentsUntouched() throws {
        let spy = CallSpy()
        try runner(spy: spy).perform(.command(command))

        XCTAssertEqual(spy.calls, ["/usr/bin/xcrun simctl runtime delete iOS-18-6"])
    }

    func testACommandThatFailsThrowsWithWhatItPrinted() {
        let spy = CallSpy()
        XCTAssertThrowsError(
            try runner(spy: spy, exitCode: 1, standardError: "device is booted")
                .perform(.command(command))
        ) { error in
            XCTAssertTrue(
                error.localizedDescription.contains("device is booted"),
                error.localizedDescription
            )
        }
    }

    func testADockerCallIsSentWithItsOwnVerbAndFullPath() throws {
        let spy = CallSpy()
        let call = DockerCall(
            verb: .delete,
            path: "/images/sha256%3Aabcdef",
            label: "DELETE /images/abcdef"
        )
        try runner(spy: spy, dockerStatus: 200).perform(.docker(call))

        XCTAssertEqual(spy.calls, ["DELETE /images/sha256%3Aabcdef"])
    }

    func testADaemonRefusalCarriesTheDaemonsOwnWords() {
        let spy = CallSpy()
        let call = DockerCall(verb: .delete, path: "/volumes/db", label: "DELETE /volumes/db")
        XCTAssertThrowsError(
            try runner(
                spy: spy,
                dockerStatus: 409,
                dockerBody: #"{"message":"volume is in use"}"#
            ).perform(.docker(call))
        ) { error in
            XCTAssertTrue(
                error.localizedDescription.contains("volume is in use"),
                error.localizedDescription
            )
        }
    }

    func testAVolumeIsUnattachedOnlyWhileTheDaemonListsNoContainerForIt() {
        let spy = CallSpy()

        XCTAssertTrue(runner(spy: spy, dockerBody: "[]").isUnattached(volume: "db"))
        XCTAssertFalse(runner(spy: spy, dockerBody: #"[{"Id":"abc"}]"#).isUnattached(volume: "db"))
        XCTAssertFalse(runner(spy: spy, dockerStatus: 500, dockerBody: "[]").isUnattached(volume: "db"))
        XCTAssertFalse(
            RemovalCallRunner(resolveDocker: { throw DockerEndpointError.unsupportedHost("none") })
                .isUnattached(volume: "db")
        )
        XCTAssertEqual(spy.calls, [])
    }

    private func runner(
        spy: CallSpy,
        exitCode: Int32 = 0,
        standardError: String = "",
        dockerStatus: Int = 200,
        dockerBody: String = "{}"
    ) -> RemovalCallRunner {
        RemovalCallRunner(
            commands: StubCommands(spy: spy, exitCode: exitCode, standardError: standardError),
            resolveDocker: {
                StubDocker(
                    spy: spy,
                    response: DockerResponse(
                        status: dockerStatus,
                        headers: [:],
                        body: Data(dockerBody.utf8)
                    )
                )
            }
        )
    }
}
