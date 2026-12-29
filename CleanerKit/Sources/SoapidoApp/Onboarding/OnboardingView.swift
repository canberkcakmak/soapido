import AppKit
import CleanerKit
import SwiftUI

struct OnboardingView: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                page
                    .id(flow.page)
                    .transition(.onboardingPage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Brand.slide, value: flow.page)
        }
        .background(Brand.windowBackground)
        .navigationTitle(AppInfo.name)
        .task { await flow.refresh() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            Task { await flow.refresh() }
        }
    }

    private var header: some View {
        HStack {
            if flow.page != .welcome {
                BrandLockup(markSize: 26)
            }
            Spacer()
        }
        .frame(height: 30)
        .padding(.horizontal, 28)
        .padding(.top, 20)
    }

    @ViewBuilder
    private var page: some View {
        switch flow.page {
        case .welcome: OnboardingWelcome()
        case .overview: OnboardingOverview()
        case .step(let permission): OnboardingStep(permission: permission)
        case .done: OnboardingDone()
        }
    }
}

private struct OnboardingWelcome: View {
    @Environment(OnboardingFlow.self) private var flow

    private struct Promise: Identifiable {
        let id: String
        let symbolName: String
        let title: String
        let body: String
    }

    private var promises: [Promise] { [
        Promise(
            id: "consent",
            symbolName: "hand.raised",
            title: L("onboarding.promise.consent.title"),
            body: L("onboarding.promise.consent.body")
        ),
        Promise(
            id: "local",
            symbolName: "lock.laptopcomputer",
            title: L("onboarding.promise.local.title"),
            body: L("onboarding.promise.local.body")
        ),
        Promise(
            id: "honest",
            symbolName: "ruler",
            title: L("onboarding.promise.honest.title"),
            body: L("onboarding.promise.honest.body")
        ),
    ] }

    var body: some View {
        OnboardingPageLayout(alignment: .center) {
            BrandMark(size: 88)
            OnboardingTitle(
                title: L("onboarding.welcome.title", AppInfo.name),
                subtitle: L("onboarding.welcome.subtitle"),
                alignment: .center
            )
            VStack(spacing: 0) {
                ForEach(Array(promises.enumerated()), id: \.element.id) { index, promise in
                    if index > 0 { Divider().opacity(Brand.quietRuleOpacity) }
                    HStack(alignment: .top, spacing: 14) {
                        SymbolChip(symbolName: promise.symbolName)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(promise.title).font(.callout.weight(.semibold))
                            Text(promise.body)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .cardSurface()
            .padding(.top, 6)
        } footer: {
            Spacer()
            Button(L("onboarding.welcome.start"), action: flow.begin)
                .buttonStyle(PrimaryCapsuleStyle())
                .keyboardShortcut(.defaultAction)
            Spacer()
        }
    }
}

private struct OnboardingOverview: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        OnboardingPageLayout {
            OnboardingTitle(
                title: L("onboarding.overview.title"),
                subtitle: L("onboarding.overview.subtitle", AppInfo.name)
            )
            VStack(spacing: 0) {
                ForEach(Array(OnboardingPermission.allCases.enumerated()), id: \.element) { index, permission in
                    if index > 0 { Divider().opacity(Brand.quietRuleOpacity) }
                    Button { flow.open(permission) } label: {
                        PermissionSummaryRow(
                            permission: permission,
                            status: flow.status(of: permission),
                            opensItsStep: true
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .cardSurface()
        } footer: {
            Button(L("onboarding.back"), action: flow.goBack)
                .buttonStyle(SecondaryCapsuleStyle())
            Spacer()
            Button(L("onboarding.overview.later"), action: flow.finish)
                .buttonStyle(SecondaryCapsuleStyle())
            Button(
                flow.settled.count == OnboardingPermission.allCases.count
                    ? L("onboarding.continue")
                    : L("onboarding.overview.start"),
                action: flow.startSteps
            )
            .buttonStyle(PrimaryCapsuleStyle())
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct OnboardingDone: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        OnboardingPageLayout(alignment: .center) {
            SymbolChip(symbolName: "checkmark", size: 56, tint: Brand.ready, wash: Brand.readyWash)
            OnboardingTitle(
                title: L("onboarding.done.title"),
                subtitle: L("onboarding.done.subtitle"),
                alignment: .center
            )
            VStack(spacing: 0) {
                ForEach(Array(OnboardingPermission.allCases.enumerated()), id: \.element) { index, permission in
                    if index > 0 { Divider().opacity(Brand.quietRuleOpacity) }
                    PermissionSummaryRow(permission: permission, status: flow.status(of: permission))
                }
            }
            .padding(.horizontal, 16)
            .cardSurface()
            AutomaticUpdateChecksSwitch(arrangement: .card)
                .padding(16)
                .cardSurface()
        } footer: {
            Button(L("onboarding.back"), action: flow.goBack)
                .buttonStyle(SecondaryCapsuleStyle())
            Spacer()
            Button(L("onboarding.done.start", AppInfo.name), action: flow.finish)
                .buttonStyle(PrimaryCapsuleStyle())
                .keyboardShortcut(.defaultAction)
        }
    }
}
