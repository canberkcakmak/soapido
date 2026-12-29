import AppKit
import CleanerKit
import SwiftUI

struct OnboardingStep: View {
    @Environment(OnboardingFlow.self) private var flow
    let permission: OnboardingPermission
    @State private var watchInterval: WatchInterval = .weekly
    @State private var opensAtLogin = true
    @State private var loginItem = LoginItemController()

    private var status: PermissionStatus { flow.status(of: permission) }
    private var number: Int { (OnboardingPermission.allCases.firstIndex(of: permission) ?? 0) + 1 }

    var body: some View {
        OnboardingPageLayout {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    MonoLabel(
                        text: L("onboarding.step.counter", number, OnboardingPermission.allCases.count),
                        tint: Brand.accent
                    )
                    Spacer()
                    OnboardingProgress(page: flow.page, settled: flow.settled)
                }
                HStack(alignment: .center, spacing: 14) {
                    SymbolChip(symbolName: permission.symbolName, size: 44)
                    Text(heading)
                        .font(.system(size: OnboardingMetrics.titleSize, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    PermissionBadge(permission: permission, status: status)
                }
                Text(explanation)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            detail
        } footer: {
            Button(L("onboarding.back"), action: flow.goBack)
                .buttonStyle(SecondaryCapsuleStyle())
            Spacer()
            actions
        }
        .disabled(flow.isAsking)
    }

    private var heading: String {
        switch permission {
        case .personalFolders: return L("onboarding.folders.title")
        case .notifications: return L("onboarding.watch.title")
        case .fullDiskAccess, .finder: return permission.title
        }
    }

    private var explanation: String {
        switch permission {
        case .fullDiskAccess: return L("onboarding.fda.body", AppInfo.name)
        case .personalFolders: return L("onboarding.folders.body")
        case .finder: return L("onboarding.finder.body", AppInfo.name)
        case .notifications: return L("onboarding.watch.body", AppInfo.name)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch permission {
        case .fullDiskAccess: FullDiskAccessGuide()
        case .personalFolders: PersonalFoldersPreview()
        case .finder:
            SettingsFallback(
                status: status,
                text: L("onboarding.finder.denied", SystemSettingsPane.automation.displayedPath)
            )
        case .notifications:
            WatchChoice(interval: $watchInterval, opensAtLogin: $opensAtLogin, status: status)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch permission {
        case .personalFolders:
            Button(L("onboarding.folders.decline")) { Task { await flow.answerPersonalFolders(false) } }
                .buttonStyle(SecondaryCapsuleStyle())
            Button(L("onboarding.folders.allow")) { Task { await flow.answerPersonalFolders(true) } }
                .buttonStyle(PrimaryCapsuleStyle())
                .keyboardShortcut(.defaultAction)
        case .fullDiskAccess, .finder, .notifications:
            if status == .granted {
                continueButton
            } else {
                notNowButton
                askButton
            }
        }
    }

    @ViewBuilder
    private var askButton: some View {
        switch permission {
        case .fullDiskAccess:
            Button(L("access.settings.open"), action: flow.openFullDiskAccessSettings)
                .buttonStyle(PrimaryCapsuleStyle())
                .keyboardShortcut(.defaultAction)
        case .finder where status == .denied:
            Button(L("access.settings.open")) { NSWorkspace.shared.open(SystemSettingsPane.automation.url) }
                .buttonStyle(PrimaryCapsuleStyle())
        case .finder:
            Button(L("onboarding.finder.ask")) { Task { await flow.askFinder() } }
                .buttonStyle(PrimaryCapsuleStyle())
                .keyboardShortcut(.defaultAction)
        case .notifications where status == .denied:
            Button(L("access.settings.open")) { NSWorkspace.shared.open(SystemSettingsPane.notifications.url) }
                .buttonStyle(PrimaryCapsuleStyle())
        case .notifications:
            Button(L("onboarding.watch.enable")) {
                Task {
                    await flow.startWatching(watchInterval, opensAtLogin: opensAtLogin, loginItem: loginItem)
                }
            }
            .buttonStyle(PrimaryCapsuleStyle())
            .keyboardShortcut(.defaultAction)
        case .personalFolders:
            EmptyView()
        }
    }

    private var continueButton: some View {
        Button(L("onboarding.continue"), action: flow.advance)
            .buttonStyle(PrimaryCapsuleStyle())
            .keyboardShortcut(.defaultAction)
    }

    private var notNowButton: some View {
        Button(L("onboarding.not_now"), action: flow.advance)
            .buttonStyle(SecondaryCapsuleStyle())
    }
}

private struct SettingsFallback: View {
    let status: PermissionStatus
    let text: String

    var body: some View {
        if status == .denied {
            Label {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Brand.attention)
            }
            .font(.callout)
        }
    }
}

private struct PersonalFoldersPreview: View {
    @Environment(OnboardingFlow.self) private var flow

    private var folders: [URL] { PersonalFolderAccess().folders() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(folders, id: \.path) { folder in
                    Label(PermissionInventory.localizedName(folder), systemImage: "folder")
                        .font(.callout)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .cardSurface()
                }
            }
            Label(
                flow.status(of: .fullDiskAccess) == .granted
                    ? L("onboarding.folders.covered")
                    : L("onboarding.folders.asks"),
                systemImage: "info.circle"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WatchChoice: View {
    @Binding var interval: WatchInterval
    @Binding var opensAtLogin: Bool
    let status: PermissionStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("settings.watch.interval"))
                    Spacer(minLength: 12)
                    Picker(L("settings.watch.interval"), selection: $interval) {
                        ForEach(WatchInterval.allCases.filter { $0 != .off }) { interval in
                            Text(interval.label).tag(interval)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Divider().opacity(Brand.quietRuleOpacity)
                CardSwitchRow(
                    title: L("onboarding.watch.login", AppInfo.name),
                    detail: L("onboarding.watch.login.detail", AppInfo.name),
                    isOn: $opensAtLogin
                )
            }
            .padding(16)
            .cardSurface()
            .disabled(status == .granted)

            SettingsFallback(
                status: status,
                text: L("onboarding.watch.denied", SystemSettingsPane.notifications.displayedPath)
            )
        }
    }
}
