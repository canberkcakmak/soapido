import XCTest
@testable import CleanerKit

final class AIPermissionCatalogueTests: XCTestCase {
    func testAnEditorIsRecognisedByItsBundleIdentifier() {
        XCTAssertEqual(AIToolIdentity.name(for: "com.todesktop.230313mzl4w4u92"), "Cursor")
        XCTAssertEqual(AIToolIdentity.name(for: "com.exafunction.windsurf"), "Windsurf")
        XCTAssertEqual(AIToolIdentity.name(for: "com.github.CopilotForXcode"), "GitHub Copilot for Xcode")
    }

    func testACommandLineAgentIsRecognisedByItsPath() {
        XCTAssertEqual(
            AIToolIdentity.name(for: "/Users/someone/.local/share/claude/versions/2.1.195"),
            "Claude Code"
        )
    }

    func testAnythingThatIsNotAnAIToolIsNotNamed() {
        XCTAssertNil(AIToolIdentity.name(for: "com.apple.Safari"))
        XCTAssertNil(AIToolIdentity.name(for: "/usr/bin/ssh"))
    }

    func testABinaryBuiltInsideAnAgentSessionIsMarkedAsTemporary() {
        let path = "/private/tmp/claude-501/-Users-someone/8291a911/scratchpad/probebin"

        XCTAssertEqual(AIToolIdentity.name(for: path), "Claude Code")
        XCTAssertTrue(AIToolIdentity.isInsideAgentScratch(path))
        XCTAssertFalse(AIToolIdentity.isInsideAgentScratch("/Applications/Cursor.app"))
    }

    func testAServiceIsNamedTheWayTheSystemNamesIt() {
        XCTAssertNotEqual(AIToolIdentity.serviceName("kTCCServiceSystemPolicyAllFiles"), "kTCCServiceSystemPolicyAllFiles")
        XCTAssertNotEqual(AIToolIdentity.serviceName("kTCCServiceAppleEvents"), "kTCCServiceAppleEvents")
        XCTAssertEqual(AIToolIdentity.serviceName("kTCCServiceLiverpool"), "kTCCServiceLiverpool")
    }
}
