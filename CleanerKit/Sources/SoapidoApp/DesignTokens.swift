import AppKit
import CleanerKit
import SwiftUI

enum Brand {
    static let accent = Color(red: 0.953, green: 0.341, blue: 0.557)

    static let accentWash = accent.opacity(0.12)
    static let accentSelected = accent.opacity(0.08)
    static let accentHover = accent.opacity(0.06)
    static let accentStroke = accent.opacity(0.35)

    static let labelTeal = Color(red: 0.31, green: 0.70, blue: 0.65)
    static let labelAmber = Color(red: 0.89, green: 0.65, blue: 0.33)
    static let labelViolet = Color(red: 0.65, green: 0.55, blue: 0.88)
    static let labelBlue = Color(red: 0.42, green: 0.61, blue: 0.90)
    static let labelGreen = Color(red: 0.42, green: 0.76, blue: 0.54)
    static let labelSky = Color(red: 0.36, green: 0.68, blue: 0.86)
    static let neutralTint = Color.gray

    static func shareTint(_ share: Double?) -> Color {
        guard let share else { return neutralTint }
        return share > 0.5 ? accent : share > 0.25 ? labelAmber : neutralTint
    }
    static let ready = labelGreen
    static let readyWash = ready.opacity(0.12)

    static let rowSelected = appearanceColor(light: Color.black.opacity(0.06), dark: Color.white.opacity(0.07))
    static let rowHover = appearanceColor(light: Color.black.opacity(0.035), dark: Color.white.opacity(0.035))
    static let chipEdge = appearanceColor(light: Color.black.opacity(0.14), dark: Color.white.opacity(0.13))
    static let meterTrack = appearanceColor(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.07))
    static let onTint = Color.white
    /// AppKit keeps only a template image's alpha.
    static var templateInk: NSColor { .black }
    static let hairline: CGFloat = 1
    static let monoTracking: CGFloat = 1.4
    static let pressedOpacity: Double = 0.84
    static let disabledOpacity: Double = 0.45

    static func chartFill(_ tint: Color) -> Color { tint.opacity(0.18) }
    static func ribbon(_ tint: Color) -> Color { tint.opacity(0.32) }
    static func ribbonDimmed(_ tint: Color) -> Color { tint.opacity(0.08) }
    static func ribbonLayerFill(_ tint: Color, lit: Bool) -> CGColor {
        NSColor(lit ? ribbon(tint) : ribbonDimmed(tint)).cgColor
    }

    static let pageBottom = appearanceColor(light: 0xF6F4F1, dark: 0x181614)

    static func page(_ top: Color) -> LinearGradient {
        LinearGradient(
            stops: [.init(color: top, location: 0), .init(color: pageBottom, location: 0.72)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static let pageSky = appearanceColor(light: 0xEDF4F8, dark: 0x1C2A33)
    static let windowBackground = page(pageSky)

    static let attention = Color.orange
    static let attentionWash = attention.opacity(0.12)

    static let failure = Color.red
    static let danger = Color.red

    static let canvas = appearanceColor(light: 0xF6F4F1, dark: 0x1B1916)
    static let cardFill = appearanceColor(light: Color.white.opacity(0.85), dark: Color.white.opacity(0.035))
    static let cardStroke = appearanceColor(light: Color.black.opacity(0.08), dark: Color.white.opacity(0.075))
    static let trackFill = appearanceColor(light: 0xE6E6EC, dark: 0x2E2E35)
    static let measuredArc = appearanceColor(light: 0xB6B6C2, dark: 0x62626E)
    static let spilledArc = labelAmber
    static let cardHeadHeight: CGFloat = 17
    static let heroRingDiameter: CGFloat = 160
    static let panelRingDiameter: CGFloat = 64
    static let heroRowWidth: CGFloat = 430
    static let sideBySideCardWidth: CGFloat = 480
    static let listMeterWidth: CGFloat = 90
    static let listFigureWidth: CGFloat = 86

    static let mapSlices: [Color] = [
        appearanceColor(light: 0x4E8FA6, dark: 0x5F9FB6),
        appearanceColor(light: 0x6B7FB8, dark: 0x8090C9),
        appearanceColor(light: 0x4F9080, dark: 0x60A492),
        appearanceColor(light: 0x8E7BA8, dark: 0xA18CBB),
        appearanceColor(light: 0xA8874E, dark: 0xBD9C63),
        appearanceColor(light: 0x7F8A99, dark: 0x94A0AF),
    ]

    static let mapRestFill = appearanceColor(light: 0xC7C7D0, dark: 0x3E3E46)

    static let mapLabel = Color.white
    static let mapRestLabel = appearanceColor(light: 0x4A4A52, dark: 0xC9C9D2)

    static let mapGap: CGFloat = 1.5
    static let mapSelectionWidth: CGFloat = 2.5
    static let mapMinimumHeight: CGFloat = 140
    static let mapLabelMinimumWidth: CGFloat = 74
    static let mapLabelMinimumHeight: CGFloat = 34
    static let mapTrashedSlice: Double = 0.32
    static let mapRefreshInterval: Double = 0.5

    static func mapSlice(_ index: Int) -> Color {
        mapSlices[((index % mapSlices.count) + mapSlices.count) % mapSlices.count]
    }

    private static func appearanceColor(light: Color, dark: Color) -> Color {
        let lightColor = NSColor(light)
        let darkColor = NSColor(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        })
    }

    private static func appearanceColor(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: Double((hex >> 16) & 0xFF) / 255,
                green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    static let settleDuration: Double = 0.42
    static let settle = Animation.smooth(duration: settleDuration)
    static let snap = Animation.easeOut(duration: 0.13)
    static let confirmSeconds: Double = 3
    static let glide = Animation.smooth(duration: 1.4)
    static let slideSeconds: Double = 0.55
    static let slide = Animation.smooth(duration: slideSeconds)
    static let sideDetailGap: CGFloat = 12
    static let flowFrameRate = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
    static let flowDetailWidth: CGFloat = 300
    static let holderMeterWidth: CGFloat = 110
    static let holderFigureWidth: CGFloat = 80
    static let holderActionsWidth: CGFloat = 170
    static let holderPartIndent: CGFloat = 45
    static let flowPulseSeconds: Double = 3.2
    static let flowPulseStrength: ClosedRange<Float> = 0.10...0.32
    static var flowPulseColours: [CGColor] {
        [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
    }

    static func flowSpring(keyPath: String, seconds: Double) -> CASpringAnimation {
        let spring = CASpringAnimation(perceptualDuration: seconds, bounce: 0)
        spring.keyPath = keyPath
        spring.duration = spring.settlingDuration
        return spring
    }
    static let orbitDuration: Double = 1.8

    static let capsuleSweep: Double = 0.02

    static let feedFadeFloor: Double = 0.15

    static func feedFade(step: Int, of count: Int) -> Double {
        guard count > 0 else { return 1 }
        return max(feedFadeFloor, 1 - Double(step) * ((1 - feedFadeFloor) / Double(count)))
    }

    static let quietRuleOpacity: Double = 0.5

    static func landing(turns: Double) -> Animation {
        .timingCurve(1.0 / 3, 2.0 / 3, 2.0 / 3, 1, duration: landingDuration(turns: turns))
    }

    static func landingDuration(turns: Double) -> Double {
        2 * turns * orbitDuration
    }

    static func landingProgress(_ fraction: Double) -> Double {
        let elapsed = min(max(fraction, 0), 1)
        return elapsed * (2 - elapsed)
    }

    static let figureSize: CGFloat = 26
    static let heroFigureSize: CGFloat = 34

    static let cornerRadius: CGFloat = 12
    static let compactCornerRadius: CGFloat = 10
    static let controlCornerRadius: CGFloat = 8
    static let gutter: CGFloat = 20
    static let pageInset: CGFloat = 24
    static let cardInset: CGFloat = 16
    static let markWidth: CGFloat = 16

    static let sidebarMinWidth: CGFloat = 224
    static let sidebarIdealWidth: CGFloat = 240
    static let sidebarMaxWidth: CGFloat = 280
    static let sidebarTitleWidth: CGFloat = 151

    static let disclosureTurn: Double = 90

    static var card: RoundedRectangle { shape(cornerRadius) }
    static var compactCard: RoundedRectangle { shape(compactCornerRadius) }
    static var control: RoundedRectangle { shape(controlCornerRadius) }
    static let row = shape(8)
    static let chip = shape(5)

    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

extension RiskTier {
    var tint: Color {
        switch self {
        case .on: return Brand.accent
        case .off: return .orange
        case .locked: return .red
        case .info: return .secondary
        }
    }

    var symbolName: String {
        switch self {
        case .on: return "checkmark.circle.fill"
        case .off: return "exclamationmark.triangle.fill"
        case .locked: return "lock.fill"
        case .info: return "info.circle"
        }
    }
}

private extension String {
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}

extension Int64 {
    var formattedBytes: String {
        Self.byteFormatter().string(fromByteCount: self).unbroken
    }

    var compactBytes: String {
        let formatter = Self.byteFormatter()
        formatter.isAdaptive = false
        return formatter.string(fromByteCount: self).unbroken
    }

    var byteParts: (count: String, unit: String) {
        let formatter = Self.byteFormatter()
        formatter.includesUnit = false
        let count = formatter.string(fromByteCount: self)
        formatter.includesUnit = true
        formatter.includesCount = false
        return (count, formatter.string(fromByteCount: self))
    }

    /// One formatter per call: `ByteCountFormatter` is not `Sendable`.
    private static func byteFormatter() -> ByteCountFormatter {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // Otherwise zero is printed as the English word "Zero".
        formatter.allowsNonnumericFormatting = false
        return formatter
    }
}

extension FindingStanding {
    var tint: Color {
        switch self {
        case .unvouched, .withdrawn, .suspicious: return Brand.attention
        case .signed, .notChecked, .stated: return .secondary
        }
    }

    var wash: Color {
        switch self {
        case .unvouched, .withdrawn, .suspicious: return Brand.attentionWash
        case .signed, .notChecked, .stated: return Brand.trackFill
        }
    }

    var symbolName: String {
        switch self {
        case .signed: return "checkmark.seal"
        case .unvouched: return "questionmark.seal"
        case .withdrawn: return "xmark.seal"
        case .suspicious: return "exclamationmark.magnifyingglass"
        case .notChecked: return "eye.slash"
        case .stated: return "info.circle"
        }
    }
}

extension AppTab {
    var tint: Color {
        switch self {
        case .overview: return Brand.accent
        case .cleanup: return Brand.labelTeal
        case .applications: return Brand.labelBlue
        case .space: return Brand.labelAmber
        case .memory: return Brand.labelGreen
        case .network: return Brand.labelSky
        case .maintenance: return Brand.labelViolet
        }
    }
}

extension ScanModule {
    var tint: Color {
        switch self {
        case .cache: return Brand.labelTeal
        case .userJunk: return Brand.labelAmber
        case .aiResidue, .aiPermissions: return Brand.labelViolet
        case .projectArtifacts: return Brand.labelGreen
        case .docker, .uninstaller: return Brand.labelBlue
        case .browserPrivacy, .memory: return Brand.accent
        case .largeAndDuplicate, .diskMap: return Brand.labelAmber
        case .startup, .security, .devServers: return Brand.labelTeal
        }
    }
}

extension MenuGauge.Kind {
    var tint: Color {
        switch self {
        case .processor: return Brand.labelTeal
        case .graphics: return Brand.labelAmber
        case .memory: return Brand.accent
        case .disk: return Brand.labelBlue
        case .network: return Brand.labelViolet
        case .battery: return Brand.labelGreen
        }
    }
}
