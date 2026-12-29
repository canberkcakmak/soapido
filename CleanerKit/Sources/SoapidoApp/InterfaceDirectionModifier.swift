import CleanerKit
import SwiftUI

extension View {
    func matchingInterfaceDirection() -> some View {
        environment(\.layoutDirection, InterfaceDirection.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    /// The ring reads as a clock, so it does not mirror in right-to-left languages.
    func readingClockwise() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }
}
