import XCTest
@testable import CleanerKit

final class KeychainInventoryTests: XCTestCase {
    private func inventory(_ entries: [KeychainEntry]) -> KeychainInventory {
        KeychainInventory(read: { entries })
    }

    private func application(name: String, identifier: String) -> ApplicationBundle {
        ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            name: name,
            bundleID: identifier
        )
    }

    func testAnEntryNamingTheProductMatches() {
        let docker = KeychainEntry(
            kind: .internet,
            service: "index.docker.io",
            account: "someone",
            label: "index.docker.io"
        )

        let found = inventory([docker]).entries(
            naming: application(name: "Docker", identifier: "com.docker.docker")
        )

        XCTAssertEqual(found, [docker])
    }

    func testAnEntryNamingTheIdentifierMatches() {
        let entry = KeychainEntry(
            kind: .generic,
            service: "com.example.notes",
            account: "",
            label: "Notes safe storage"
        )

        XCTAssertEqual(
            inventory([entry]).entries(naming: application(name: "Notes", identifier: "com.example.notes")),
            [entry]
        )
    }

    func testTheMakersNameAloneDoesNotMatch() {
        let website = KeychainEntry(
            kind: .internet,
            service: "accounts.google.com",
            account: "somebody",
            label: "accounts.google.com"
        )

        XCTAssertEqual(
            inventory([website]).entries(
                naming: application(name: "Android Studio", identifier: "com.google.android.studio")
            ),
            []
        )
    }

    func testAVeryShortProductNameMatchesNothing() {
        let entry = KeychainEntry(kind: .generic, service: "sandbox", account: "", label: "")

        XCTAssertEqual(
            inventory([entry]).entries(naming: application(name: "Box", identifier: "com.box.app")),
            []
        )
    }

    func testAnEntryWithNoServiceIsPrintedByItsLabel() {
        let entry = KeychainEntry(kind: .generic, service: "", account: "", label: "Zoom token")

        XCTAssertEqual(entry.subject, "Zoom token")
    }

    func testAnEntryPrintsItsServiceAndAccountTogether() {
        let entry = KeychainEntry(
            kind: .internet,
            service: "index.docker.io",
            account: "someone",
            label: "index.docker.io"
        )

        XCTAssertEqual(entry.subject, "index.docker.io · someone")
    }
}
