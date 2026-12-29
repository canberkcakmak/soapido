import AppKit

enum MenuBarMark {
    static let dotDiameter: CGFloat = 5
    static let dotGap: CGFloat = 1

    static let plain: NSImage? = {
        guard let image = AppResources.image(named: "MenuBarIcon") else { return nil }
        image.isTemplate = true
        return image
    }()

    static let withUpdateDot: NSImage? = plain.map(dotted)

    static func image(updateWaiting: Bool) -> NSImage? {
        updateWaiting ? withUpdateDot : plain
    }

    static func dotRect(in bounds: NSRect) -> NSRect {
        NSRect(
            x: bounds.maxX - dotDiameter,
            y: bounds.maxY - dotDiameter,
            width: dotDiameter,
            height: dotDiameter
        )
    }

    static func dotted(_ mark: NSImage) -> NSImage {
        let size = NSSize(width: mark.size.width + dotDiameter, height: mark.size.height)
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current else { return false }
            mark.draw(in: NSRect(origin: bounds.origin, size: mark.size))
            let dot = dotRect(in: bounds)
            context.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -dotGap, dy: -dotGap)).fill()
            context.compositingOperation = .sourceOver
            Brand.templateInk.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
