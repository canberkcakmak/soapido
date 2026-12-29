import XCTest
@testable import CleanerKit

final class CommandRedactionTests: XCTestCase {
    private static let hidden = "(hidden)"

    func testTheValueAfterASecretFlagIsHiddenAndTheFlagIsNot() {
        let redacted = CommandRedaction.redacted(
            ["/opt/homebrew/bin/cloudflared", "tunnel", "run", "--token", "eyJhIjoiNGZm"],
            placeholder: Self.hidden
        )

        XCTAssertEqual(
            redacted,
            ["/opt/homebrew/bin/cloudflared", "tunnel", "run", "--token", Self.hidden]
        )
    }

    func testASecretPassedWithAnEqualsSignLosesOnlyItsValue() {
        let redacted = CommandRedaction.redacted(
            ["/usr/local/bin/tool", "--api-key=abc123", "--port=8080"],
            placeholder: Self.hidden
        )

        XCTAssertEqual(redacted, ["/usr/local/bin/tool", "--api-key=" + Self.hidden, "--port=8080"])
    }

    func testOnlyTheArgumentImmediatelyAfterTheFlagIsHidden() {
        let redacted = CommandRedaction.redacted(
            ["/bin/tool", "--password", "hunter2", "--verbose", "--out", "/tmp/log"],
            placeholder: Self.hidden
        )

        XCTAssertEqual(
            redacted,
            ["/bin/tool", "--password", Self.hidden, "--verbose", "--out", "/tmp/log"]
        )
    }

    func testAnOrdinaryCommandIsLeftExactlyAsItIs() {
        let command = ["/bin/bash", "/Users/someone/run.sh", "--quiet"]

        XCTAssertEqual(CommandRedaction.redacted(command, placeholder: Self.hidden), command)
    }

    func testASecretFlagWithNothingAfterItIsHarmless() {
        XCTAssertEqual(
            CommandRedaction.redacted(["/bin/tool", "--token"], placeholder: Self.hidden),
            ["/bin/tool", "--token"]
        )
    }
}
