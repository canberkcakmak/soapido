import AppKit
import SwiftUI

struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        if let image = NSImage.brandMark {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

struct BrandLockup: View {
    var markSize: CGFloat = 30
    var nameSize: CGFloat?

    var body: some View {
        HStack(spacing: markSize * 0.16) {
            BrandMark(size: markSize)
            Text(verbatim: AppInfo.name)
                .font(.system(size: nameSize ?? markSize * 0.56, weight: .bold))
                .tracking(-0.3)
        }
        .accessibilityElement()
        .accessibilityLabel(AppInfo.name)
    }
}

private extension NSImage {
    static let brandMark: NSImage? = AppResources.image(named: "Mark")
}
