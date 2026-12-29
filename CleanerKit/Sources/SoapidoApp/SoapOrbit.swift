import CleanerKit
import SwiftUI

struct SoapOrbit: View {
    var diameter: CGFloat
    var lineWidth: CGFloat

    var body: some View {
        RingReading(diameter: diameter, lineWidth: lineWidth, isTravelling: true)
    }
}
