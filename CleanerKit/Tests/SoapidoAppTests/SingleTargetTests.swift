import SwiftUI
import XCTest
@testable import SoapidoApp

@MainActor
final class SingleTargetTests: XCTestCase {
    private struct Row: View {
        let press: () -> Void

        var body: some View {
            Button(action: press) {
                HStack {
                    Text("Safari")
                    Spacer()
                    Image(systemName: "chevron.forward")
                }
                .frame(width: 200, height: 40)
                .singleTarget()
            }
            .buttonStyle(.plain)
        }
    }

    func testAPressAnywhereOnTheLabelReachesTheButton() async throws {
        try XCTSkipIf(NSScreen.screens.isEmpty, "a window that is not on a screen gets no presses")
        var presses = 0
        let size = CGSize(width: 200, height: 40)
        let shown = MarketingRenderer.host(Row { presses += 1 }, size: size, chrome: .bare, appearance: .aqua)
        defer { MarketingRenderer.close(shown) }
        await MarketingRenderer.settle(for: .milliseconds(300))

        for x in [20, 100, 190] as [CGFloat] {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                shown.window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: size.height / 2), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: shown.window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                )))
                await MarketingRenderer.settle(for: .milliseconds(50))
            }
        }

        XCTAssertEqual(presses, 3)
    }
}
