import AppKit
import XCTest
@testable import SoapidoApp

@MainActor
final class MenuBarMarkTests: XCTestCase {
    func testTheDotShowsOnlyWhileAnUpdateWaits() throws {
        let plain = try XCTUnwrap(MenuBarMark.image(updateWaiting: false))
        let dotted = try XCTUnwrap(MenuBarMark.image(updateWaiting: true))

        XCTAssertTrue(plain === MenuBarMark.plain)
        XCTAssertEqual(dotted.size.width, plain.size.width + MenuBarMark.dotDiameter)
        XCTAssertEqual(dotted.size.height, plain.size.height)
    }

    func testTheDottedMarkIsStillATemplate() throws {
        XCTAssertTrue(try XCTUnwrap(MenuBarMark.withUpdateDot).isTemplate)
    }

    func testTheDotIsDrawnWithAGapAroundIt() throws {
        let dotted = try XCTUnwrap(MenuBarMark.withUpdateDot)
        let dot = MenuBarMark.dotRect(in: NSRect(origin: .zero, size: dotted.size))
        let bitmap = try render(dotted)

        XCTAssertEqual(alpha(in: bitmap, at: NSPoint(x: dot.midX, y: dot.midY)), 1, accuracy: 0.01)
        XCTAssertEqual(alpha(in: bitmap, at: NSPoint(x: dot.minX - MenuBarMark.dotGap / 2, y: dot.midY)), 0, accuracy: 0.01)
    }

    private let scale: CGFloat = 2

    private func render(_ image: NSImage) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(image.size.width * scale),
            pixelsHigh: Int(image.size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    private func alpha(in bitmap: NSBitmapImageRep, at point: NSPoint) -> CGFloat {
        let row = Int((bitmap.size.height - point.y) * scale)
        return bitmap.colorAt(x: Int(point.x * scale), y: row)?.alphaComponent ?? -1
    }
}
