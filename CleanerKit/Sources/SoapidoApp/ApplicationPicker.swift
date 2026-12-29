import AppKit
import CleanerKit
import SwiftUI

enum UninstallerRow: Hashable {
    case leftovers
    case application(path: String)
}

struct ApplicationPicker: View {
    @Environment(CleanerStore.self) private var store
    @Environment(InstalledApplicationIndex.self) private var index
    @Binding var selection: UninstallerRow?
    let chosenURL: URL?
    let leftoverCaption: String?
    @Binding var batch: [URL]
    let onChooseElsewhere: () -> Void

    @State private var query = ""
    @AppStorage("uninstall.order") private var order: ApplicationOrder = .name

    private var matches: [ApplicationBundle] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let found = trimmed.isEmpty ? index.applications : index.applications.filter { application in
            application.name.localizedCaseInsensitiveContains(trimmed)
                || (application.bundleID?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
        return order.sorted(found, in: index)
    }

    private func isInBatch(_ url: URL) -> Binding<Bool> {
        Binding {
            batch.contains { $0.path == url.path }
        } set: { isOn in
            batch.removeAll { $0.path == url.path }
            if isOn { batch.append(url) }
        }
    }

    private func caption(for application: ApplicationBundle) -> String? {
        let size = index.sizes[application.url.path].map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        }
        let parts = [size, application.bundleID].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var chosenOutsideList: (url: URL, isGone: Bool)? {
        guard index.hasRead,
              let chosenURL,
              !index.applications.contains(where: { $0.url.path == chosenURL.path })
        else { return nil }
        return (chosenURL, !FileManager.default.fileExists(atPath: chosenURL.path))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                TextField(L("uninstall.installed.search"), text: $query)
                    .textFieldStyle(.roundedBorder)
                Picker(L("uninstall.order"), selection: $order) {
                    ForEach(ApplicationOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                if order == .size && index.isMeasuringSizes {
                    Text(L("uninstall.order.measuring"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)

            List(selection: $selection) {
                Section {
                    PickerLabel(
                        title: L("uninstall.leftovers.title"),
                        caption: leftoverCaption,
                        symbolName: GroupSymbol.name(for: UninstallGroup.leftovers)
                    )
                    .tag(UninstallerRow.leftovers)
                }

                if let chosen = chosenOutsideList {
                    Section(chosen.isGone ? L("uninstall.gone.section") : L("uninstall.elsewhere.section")) {
                        PickerLabel(
                            title: chosen.url.deletingPathExtension().lastPathComponent,
                            caption: chosen.isGone
                                ? L("uninstall.gone")
                                : chosen.url.deletingLastPathComponent().path,
                            symbolName: chosen.isGone ? "app.dashed" : nil,
                            iconPath: chosen.isGone ? nil : chosen.url.path
                        )
                        .tag(UninstallerRow.application(path: chosen.url.path))
                    }
                }

                Section(index.hasRead
                    ? L("uninstall.installed.section", index.applications.count)
                    : L("uninstall.installed.reading")
                ) {
                    ForEach(matches, id: \.url.path) { application in
                        HStack(spacing: 8) {
                            Toggle(L("uninstall.batch.check"), isOn: isInBatch(application.url))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .help(L("uninstall.batch.check"))
                            PickerLabel(
                                title: application.name,
                                caption: caption(for: application),
                                iconPath: application.url.path
                            )
                        }
                        .tag(UninstallerRow.application(path: application.url.path))
                    }
                    if index.hasRead && matches.isEmpty {
                        Text(L("uninstall.installed.none"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            Divider()
            Button(L("uninstall.target.choose"), action: onChooseElsewhere)
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(Brand.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .task { await index.refreshIfChanged() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            Task { await index.refreshIfChanged() }
        }
        .onChange(of: store.isCleaning) { _, isCleaning in
            guard !isCleaning else { return }
            Task { await index.refreshIfChanged() }
        }
        .task(id: order) {
            if order == .size { await index.measureSizes() }
        }
    }
}

enum ApplicationOrder: String, CaseIterable, Identifiable {
    case name
    case size
    case installed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return L("uninstall.order.name")
        case .size: return L("uninstall.order.size")
        case .installed: return L("uninstall.order.installed")
        }
    }

    @MainActor
    func sorted(_ applications: [ApplicationBundle], in index: InstalledApplicationIndex) -> [ApplicationBundle] {
        switch self {
        case .name:
            return applications
        case .size:
            return applications.enumerated().sorted { lhs, rhs in
                let left = index.sizes[lhs.element.url.path] ?? -1
                let right = index.sizes[rhs.element.url.path] ?? -1
                return left == right ? lhs.offset < rhs.offset : left > right
            }.map(\.element)
        case .installed:
            return applications.enumerated().sorted { lhs, rhs in
                let left = index.installedDates[lhs.element.url.path] ?? .distantPast
                let right = index.installedDates[rhs.element.url.path] ?? .distantPast
                return left == right ? lhs.offset < rhs.offset : left > right
            }.map(\.element)
        }
    }
}

private struct PickerLabel: View {
    let title: String
    let caption: String?
    var symbolName: String?
    var iconPath: String?

    var body: some View {
        HStack(spacing: 10) {
            if let iconPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: iconPath))
                    .resizable()
                    .frame(width: 24, height: 24)
            } else if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppTab.applications.tint)
                    .frame(width: 24, height: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(1)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
