import SwiftUI

private struct TabTintKey: EnvironmentKey {
    static let defaultValue: Color = Brand.accent
}

extension EnvironmentValues {
    var tabTint: Color {
        get { self[TabTintKey.self] }
        set { self[TabTintKey.self] = newValue }
    }
}

struct MonoLabel: View {
    let text: String
    var symbol: String?
    var tint: Color
    var tracking: CGFloat = Brand.monoTracking

    var body: some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(tracking)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
    }
}

struct MonoChip: View {
    let text: String
    var tint: Color?

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(tint ?? .secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Brand.chip.strokeBorder(tint ?? Brand.chipEdge, lineWidth: Brand.hairline))
    }
}

struct CardHead: View {
    let label: MonoLabel
    let chips: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((0...chips.count).reversed(), id: \.self) { shown in
                HStack(spacing: 6) {
                    label
                    Spacer(minLength: 4)
                    ForEach(chips.prefix(shown), id: \.self) { MonoChip(text: $0) }
                }
            }
        }
        .frame(minHeight: Brand.cardHeadHeight)
    }
}

struct Figure: View {
    let value: String
    var unit: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: 32, weight: .semibold))
                .monospacedDigit()
            if let unit {
                Text(unit)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

struct MonoFoot: View {
    static let separator = " · "
    let text: String

    var body: some View {
        let facts = text.components(separatedBy: Self.separator)
        ViewThatFits(in: .horizontal) {
            ForEach((1...facts.count).reversed(), id: \.self) { shown in
                Text(facts.prefix(shown).joined(separator: Self.separator))
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(.secondary)
        .truncationMode(.tail)
    }
}

struct Meter: View {
    let fraction: Double
    var tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.meterTrack)
                Capsule()
                    .fill(tint)
                    .frame(width: fraction > 0 ? max(geometry.size.width * min(fraction, 1), height) : 0)
            }
        }
        .frame(height: height)
    }
}

extension View {
    func singleTarget() -> some View {
        allowsHitTesting(false)
            .contentShape(Rectangle())
    }

    func pageContent(underRule: Bool = false) -> some View {
        padding(.horizontal, Brand.pageInset)
            .padding(.bottom, Brand.pageInset)
            .padding(.top, underRule ? Brand.pageInset : 8)
    }

    func cardSurface() -> some View {
        background(Brand.cardFill, in: Brand.card)
            .overlay(Brand.card.strokeBorder(Brand.cardStroke, lineWidth: Brand.hairline))
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = Brand.cardInset
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
    }
}

struct StatusChip: View {
    let label: String
    var tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .overlay(Capsule().strokeBorder(Brand.chipEdge, lineWidth: Brand.hairline))
    }
}

struct PrimaryCapsuleStyle: ButtonStyle {
    var isCompact = false

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(isPressed: configuration.isPressed) {
            configuration.label
                .capsuleText(isCompact: isCompact)
                .foregroundStyle(Brand.onTint)
                .background(Capsule().fill(Brand.accent))
        }
    }
}

struct SecondaryCapsuleStyle: ButtonStyle {
    var isCompact = false

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(isPressed: configuration.isPressed) {
            configuration.label
                .capsuleText(isCompact: isCompact)
                .overlay(Capsule().strokeBorder(Brand.chipEdge, lineWidth: Brand.hairline))
                .contentShape(Capsule())
        }
    }
}

private extension View {
    func capsuleText(isCompact: Bool) -> some View {
        font(.system(size: isCompact ? 12.5 : 13, weight: .semibold))
            .padding(.horizontal, isCompact ? 14 : 20)
            .padding(.vertical, isCompact ? 8 : 10)
    }
}

private struct CapsuleButtonBody<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    let isPressed: Bool
    @ViewBuilder var content: Content

    var body: some View {
        content.opacity(isEnabled ? (isPressed ? Brand.pressedOpacity : 1) : Brand.disabledOpacity)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    // Not `fixedSize`: squeezed, it would ask for a line per word and raise the window's
                    // minimum height.
                    .lineLimit(2)
            }
            Spacer(minLength: 16)
            trailing
                .padding(.top, 2)
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}
