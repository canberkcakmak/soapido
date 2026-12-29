import AppKit
import CleanerKit
import SwiftUI

struct FullDiskAccessGuide: View {
    @Environment(OnboardingFlow.self) private var flow
    @State private var isDemonstrating = false

    static let demonstrationDelay: Duration = .milliseconds(700)

    private var isGranted: Bool { flow.status(of: .fullDiskAccess) == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(SystemSettingsPane.fullDiskAccess.displayedPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    AppIcon(bundlePath: Bundle.main.bundlePath, size: 28)
                    Text(verbatim: AppInfo.name)
                        .font(.callout.weight(.medium))
                    Spacer()
                    SwitchSketch(isOn: isGranted || isDemonstrating)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Brand.rowSelected, in: Brand.control)
                Text(isGranted ? L("onboarding.fda.granted") : L("onboarding.fda.how", AppInfo.name))
                    .font(.callout)
                    .foregroundStyle(isGranted ? AnyShapeStyle(Brand.ready) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                if !isGranted {
                    Divider().opacity(Brand.quietRuleOpacity)
                    QuitPromptHint()
                        .font(.callout)
                }
            }
            .padding(16)
            .cardSurface()

            if flow.hasOpenedFullDiskAccess, !isGranted {
                dragFallback
            }
        }
        .task {
            do {
                try await Task.sleep(for: Self.demonstrationDelay)
            } catch {
                return
            }
            isDemonstrating = true
        }
        .task(id: flow.page) { await flow.watchFullDiskAccess() }
    }

    private var dragFallback: some View {
        HStack(spacing: 12) {
            AppIcon(bundlePath: Bundle.main.bundlePath, size: 36)
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .accessibilityLabel(AppInfo.name)
            Text(L("onboarding.fda.drag", AppInfo.name))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .cardSurface()
        .transition(.opacity)
    }
}

private struct SwitchSketch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? Brand.accent : Brand.meterTrack)
            .frame(width: 32, height: 19)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Brand.onTint)
                    .padding(2)
            }
            .animation(Brand.settle, value: isOn)
            .accessibilityHidden(true)
    }
}
