import SwiftUI
import XCTest
@testable import SoapidoApp

final class ComponentsTests: XCTestCase {
    @MainActor
    func testALongSubtitleAsksForNoTallerWindow() {
        for tab in AppTab.allCases {
            let header = PageHeader(title: tab.title, subtitle: tab.purpose)
            let least = NSHostingController(rootView: header).sizeThatFits(in: .zero)
            XCTAssertLessThan(least.height, 110, tab.title)
        }
    }

    @MainActor
    func testAFigureIsNeverSplitFromItsUnit() {
        XCTAssertNil(Int64(51_840_000_000).formattedBytes.firstIndex(of: " "))
        XCTAssertNil(Int64(51_840_000_000).compactBytes.firstIndex(of: " "))
    }
}
