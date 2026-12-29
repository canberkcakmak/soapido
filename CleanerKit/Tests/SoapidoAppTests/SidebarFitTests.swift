import AppKit
import XCTest
@testable import CleanerKit
@testable import SoapidoApp

final class SidebarFitTests: XCTestCase {
    private let titleFont = NSFont.systemFont(ofSize: 13)

    private static let rowTitleKeys = [
        "tab.overview",
        "tab.cleanup",
        "tab.applications",
        "tab.space",
        "tab.memory",
        "tab.network",
        "tab.maintenance",
        "history.title",
        "sidebar.tools",
        "ui.access",
        "settings.title"
    ]

    func testEveryRowTitleFitsTheSidebarInEveryLanguage() throws {
        for localization in localizationBundle.localizations {
            let table = try table(localization)
            for key in Self.rowTitleKeys {
                let title = try XCTUnwrap(table[key], "\(localization): \(key)")
                let width = (title as NSString).size(withAttributes: [.font: titleFont]).width
                XCTAssertLessThanOrEqual(
                    width,
                    Brand.sidebarTitleWidth,
                    "\(localization)/\(key) needs \(width) pt of a \(Brand.sidebarTitleWidth) pt row"
                )
            }
        }
    }

    func testTheMeasuredListNamesEveryRowTheSidebarDraws() throws {
        var measured: Set<String> = []
        for localization in localizationBundle.localizations {
            let table = try table(localization)
            measured.formUnion(Self.rowTitleKeys.compactMap { table[$0] })
        }

        for tab in AppTab.allCases {
            XCTAssertTrue(measured.contains(tab.title), tab.rawValue)
        }
    }

    func testTheMeasuredTitleWidthFitsInsideTheColumn() {
        XCTAssertLessThan(Brand.sidebarTitleWidth, Brand.sidebarMinWidth)
        XCTAssertLessThan(Brand.sidebarMinWidth, Brand.sidebarIdealWidth)
        XCTAssertLessThan(Brand.sidebarIdealWidth, Brand.sidebarMaxWidth)
    }

    private func table(_ localization: String) throws -> [String: String] {
        let url = try XCTUnwrap(
            localizationBundle.url(
                forResource: "Localizable",
                withExtension: "strings",
                subdirectory: nil,
                localization: localization
            ),
            "no table for \(localization)"
        )
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }
}
