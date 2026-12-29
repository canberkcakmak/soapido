import CleanerKit
import SwiftUI

enum OnboardingMetrics {
    static let columnWidth: CGFloat = 560
    static let titleSize: CGFloat = 26
    static let chipSize: CGFloat = 34
    static let arrivalLift: CGFloat = 14
    static let footerGap: CGFloat = 32
}

struct OnboardingPageLayout<Content: View, Footer: View>: View {
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: OnboardingMetrics.footerGap) {
                    VStack(alignment: alignment, spacing: Brand.gutter) { content }
                        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
                    HStack(spacing: 10) { footer }
                }
                .frame(width: OnboardingMetrics.columnWidth)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct OnboardingTitle: View {
    let title: String
    let subtitle: String
    var alignment: TextAlignment = .leading

    var body: some View {
        VStack(alignment: alignment == .center ? .center : .leading, spacing: 8) {
            Text(title)
                .font(.system(size: OnboardingMetrics.titleSize, weight: .bold))
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(alignment)
    }
}

struct SymbolChip: View {
    let symbolName: String
    var size: CGFloat = OnboardingMetrics.chipSize
    var tint: Color = Brand.accent
    var wash: Color = Brand.accentWash

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(wash, in: Brand.control)
    }
}

struct PermissionBadge: View {
    let permission: OnboardingPermission
    let status: PermissionStatus

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            Text(permission.word(for: status))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .overlay(Capsule().strokeBorder(stroke, lineWidth: Brand.hairline))
        .animation(Brand.settle, value: status)
    }

    private var isRecommendation: Bool {
        permission == .fullDiskAccess && status != .granted
    }

    private var symbol: String? {
        switch status {
        case .granted: return "checkmark.circle.fill"
        case .denied where permission != .personalFolders: return "exclamationmark.circle.fill"
        default: return nil
        }
    }

    private var tint: Color {
        switch status {
        case .granted: return Brand.ready
        case .denied where permission != .personalFolders: return Brand.attention
        default: return isRecommendation ? Brand.accent : .secondary
        }
    }

    private var stroke: Color {
        isRecommendation ? Brand.accentStroke : Brand.chipEdge
    }
}

struct PermissionSummaryRow: View {
    let permission: OnboardingPermission
    let status: PermissionStatus
    var opensItsStep = false

    var body: some View {
        HStack(spacing: 14) {
            SymbolChip(symbolName: permission.symbolName)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.callout.weight(.semibold))
                Text(permission.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            PermissionBadge(permission: permission, status: status)
            if opensItsStep {
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

struct CardSwitchRow: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Brand.accent)
        }
    }
}

struct OnboardingProgress: View {
    let page: OnboardingPage
    let settled: Set<OnboardingPermission>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingPermission.allCases) { permission in
                Capsule()
                    .fill(fill(for: permission))
                    .frame(width: page == .step(permission) ? 26 : 8, height: 8)
            }
        }
        .animation(Brand.settle, value: page)
        .animation(Brand.settle, value: settled)
        .accessibilityHidden(true)
    }

    private func fill(for permission: OnboardingPermission) -> Color {
        if page == .step(permission) || settled.contains(permission) { return Brand.accent }
        return Brand.meterTrack
    }
}

extension AnyTransition {
    /// Direction-free: SwiftUI fixes the outgoing page's transition before it knows the direction.
    static var onboardingPage: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: OnboardingMetrics.arrivalLift)),
            removal: .opacity
        )
    }
}
