import XCTest
@testable import CleanerKit

final class ProgramSignatureTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("signature-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheSignatureSubjectSkipsTheInterpreter() throws {
        let script = directory.appendingPathComponent("run.sh")
        try "#!/bin/bash\necho hello\n".write(to: script, atomically: true, encoding: .utf8)

        XCTAssertEqual(
            ProgramSignatureProbe.subject(of: ["/bin/bash", script.path]),
            script.path
        )
    }

    func testTheSubjectFallsBackToTheFirstElementWhenNothingExists() {
        XCTAssertEqual(
            ProgramSignatureProbe.subject(of: ["/opt/gone/tool", "--serve"]),
            "/opt/gone/tool"
        )
        XCTAssertNil(ProgramSignatureProbe.subject(of: []))
    }

    func testAProgramInAGatedFolderIsNamedRatherThanRead() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for folder in ["Documents", "Desktop", "Downloads"] {
            let program = home.appendingPathComponent("\(folder)/tools/publish.sh")
            XCTAssertEqual(ProgramSignatureProbe.signature(of: program), .gated, folder)
        }
    }

    func testAGatedProgramIsNotReportedAsUnvouched() {
        XCTAssertFalse(ProgramSignature.gated.isUnvouched)
        XCTAssertNotEqual(ProgramSignature.gated.label, "startup.signature.gated")
    }

    func testAProgramThatIsNotOnDiskIsMissingRatherThanUnsigned() {
        XCTAssertEqual(
            ProgramSignatureProbe.signature(of: directory.appendingPathComponent("absent")),
            .missing
        )
    }

    func testAShebangScriptIsAScriptAndNotAnUnsignedBinary() throws {
        let script = directory.appendingPathComponent("run.sh")
        try "#!/bin/sh\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)

        XCTAssertEqual(ProgramSignatureProbe.signature(of: script), .script)
        XCTAssertTrue(ProgramSignature.script.isUnvouched)
    }

    func testAFileWithNoShebangAndNoSignatureIsUnsigned() throws {
        let blob = directory.appendingPathComponent("blob")
        try Data([0xCA, 0xFE, 0xBA, 0xBE, 0x00]).write(to: blob)

        XCTAssertEqual(ProgramSignatureProbe.signature(of: blob), .unsigned)
    }

    func testASystemBinaryIsRecognisedAsApple() {
        XCTAssertEqual(
            ProgramSignatureProbe.signature(of: URL(fileURLWithPath: "/bin/bash")),
            .apple
        )
    }

    func testOnlyAppleAndANamedCertificateCountAsVouchedFor() {
        XCTAssertFalse(ProgramSignature.apple.isUnvouched)
        XCTAssertFalse(ProgramSignature.identified(name: "Docker Inc").isUnvouched)
        XCTAssertTrue(ProgramSignature.adHoc.isUnvouched)
        XCTAssertTrue(ProgramSignature.unsigned.isUnvouched)
        XCTAssertTrue(ProgramSignature.broken(status: -67061).isUnvouched)
        XCTAssertTrue(ProgramSignature.missing.isUnvouched)
    }
}
