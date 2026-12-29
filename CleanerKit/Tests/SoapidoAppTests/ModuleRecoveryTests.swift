import CleanerKit
import XCTest
@testable import SoapidoApp

final class ModuleRecoveryTests: XCTestCase {
    private let application = URL(fileURLWithPath: "/Applications/Docker.app")

    func testTheDockerModuleOffersToStartTheApplication() {
        XCTAssertNotNil(
            ModuleRecovery.offer(forModuleID: ScanModule.docker.id, applicationURL: application)
        )
    }

    func testNothingIsOfferedWhenTheApplicationIsNotInstalled() {
        XCTAssertNil(
            ModuleRecovery.offer(forModuleID: ScanModule.docker.id, applicationURL: nil)
        )
    }

    func testNoOtherModuleGrowsAButton() {
        for module in ScanModule.allCases where module != .docker {
            XCTAssertNil(
                ModuleRecovery.offer(forModuleID: module.id, applicationURL: application),
                module.rawValue
            )
        }
    }

    func testTheModuleIdentifierMatchesTheCleanerItBuilds() {
        XCTAssertEqual(ScanModule.docker.id, DockerCleaner().id)
    }
}
