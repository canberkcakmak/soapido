import AppKit
import CleanerKit
import SwiftUI

@MainActor
@Observable
final class DockerMemoryWatch {
    static let refreshInterval: Duration = .seconds(60)

    private(set) var memory: DockerMemory?
    @ObservationIgnored private var lastFailure: String?

    func run(reading read: @escaping @Sendable () async throws -> DockerMemory) async {
        while !Task.isCancelled {
            await load(read)
            do {
                try await Task.sleep(for: Self.refreshInterval)
            } catch {
                return
            }
        }
    }

    func load(_ read: @Sendable () async throws -> DockerMemory) async {
        do {
            memory = try await read()
            lastFailure = nil
        } catch {
            memory = nil
            let failure = error.localizedDescription
            guard failure != lastFailure else { return }
            lastFailure = failure
            CleanerLog.memory.notice("docker memory not read: \(failure, privacy: .public)")
        }
    }
}

struct DockerMemoryCard: View {
    @Environment(CleanerStore.self) private var store
    let memory: DockerMemory
    let holder: MemoryHolder?
    let reload: () async -> Void

    @State private var isRestarting = false
    private static let bundleIdentifier = "com.docker.docker"

    var body: some View {
        let advice = memory.advice(heldBytes: holder?.footprintBytes)
        let offersRestart = holder?.canEnd == true && advice.contains { if case .restart = $0 { true } else { false } }
        return VStack(alignment: .leading, spacing: 10) {
            MonoLabel(text: L("docker.memory.title"), symbol: "shippingbox", tint: .secondary)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 32) {
                        figure(L("docker.memory.allocated"), L("docker.memory.gigabytes", memory.configuredGigabytes))
                        if let holder {
                            figure(L("docker.memory.held"), holder.footprintBytes.formattedBytes)
                        }
                        figure(
                            L("docker.memory.used"),
                            memory.containersUsedBytes.formattedBytes,
                            foot: L("docker.memory.containers", memory.runningContainers)
                        )
                    }
                    if advice.isEmpty {
                        adviceLine(L("docker.memory.fine"))
                    }
                    ForEach(Array(advice.enumerated()), id: \.offset) { _, entry in
                        adviceLine(text(for: entry))
                    }
                    HStack(spacing: 8) {
                        if offersRestart, let holder {
                            restartButton(holder)
                        }
                        if let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) {
                            Button {
                                open(application)
                            } label: {
                                MonoChip(text: L("docker.memory.open"))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if offersRestart {
                        Text(L("docker.memory.restart.warning"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func figure(_ label: String, _ value: String, foot: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            MonoFoot(text: label)
            Text(value)
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
            if let foot {
                MonoFoot(text: foot)
            }
        }
    }

    private func adviceLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func text(for advice: DockerMemoryAdvice) -> String {
        switch advice {
        case .restart(let excess):
            return L("docker.memory.restart.advice", excess.formattedBytes)
        case .lowerLimit(let gigabytes):
            return L(
                "docker.memory.limit.advice",
                memory.configuredGigabytes,
                memory.containersUsedBytes.formattedBytes,
                gigabytes
            )
        }
    }

    private func restartButton(_ holder: MemoryHolder) -> some View {
        ConfirmingButton {
            isRestarting = true
            Task {
                await store.end(holder, relaunch: true)
                isRestarting = false
                await reload()
            }
        } label: {
            MonoChip(text: L("docker.memory.restart"))
        } armed: {
            MonoChip(text: L("docker.memory.restart.confirm"), tint: Brand.danger)
        }
        .disabled(isRestarting)
    }

    private func open(_ application: URL) {
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: application, configuration: NSWorkspace.OpenConfiguration())
            } catch {
                CleanerLog.app.error("could not open Docker Desktop: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

private struct DockerMemoryReaderKey: EnvironmentKey {
    static let defaultValue: @Sendable () async throws -> DockerMemory = { try await DockerMemory.current() }
}

extension EnvironmentValues {
    var dockerMemory: @Sendable () async throws -> DockerMemory {
        get { self[DockerMemoryReaderKey.self] }
        set { self[DockerMemoryReaderKey.self] = newValue }
    }
}
