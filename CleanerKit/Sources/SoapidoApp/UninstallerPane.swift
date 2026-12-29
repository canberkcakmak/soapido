import AppKit
import CleanerKit
import SwiftUI
import UniformTypeIdentifiers

struct UninstallerPane: View {
    @Environment(CleanerStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(InstalledApplicationIndex.self) private var index
    let onOpenAccess: () -> Void

    @State private var selection: UninstallerRow?
    @State private var batch: [URL] = []
    @State private var chosenIsRunning: Bool?

    private var module: CleanerStore.Module? {
        store.modules.first { $0.id == ScanModule.uninstaller.id }
    }

    private var chosenURL: URL? { preferences.uninstallTargets.first }

    private var leftoverGroups: [CleanerStore.Group] {
        guard let module, module.state == .ready else { return [] }
        return store.groups(in: module).filter {
            $0.id == UninstallGroup.leftovers || $0.id == UninstallGroup.notes
        }
    }

    private var leftoverCaption: String? {
        guard let leftovers = leftoverGroups.first(where: { $0.id == UninstallGroup.leftovers }) else {
            return nil
        }
        return L("ui.items_and_bytes", leftovers.totalBytes.formatted, leftovers.items.count)
    }

    var body: some View {
        HStack(spacing: 0) {
            ApplicationPicker(
                selection: $selection,
                chosenURL: chosenURL,
                leftoverCaption: leftoverCaption,
                batch: $batch,
                onChooseElsewhere: chooseElsewhere
            )
            .frame(width: 290)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .uninstallDropTarget { url in selection = .application(path: url.path) }
        .onAppear {
            if selection == nil, let chosenURL {
                selection = .application(path: chosenURL.path)
            }
        }
        .onChange(of: selection) { _, row in
            guard !isBatch else {
                if case .application(let path) = row {
                    let url = URL(fileURLWithPath: path)
                    if batch.contains(where: { $0.path == path }) {
                        batch.removeAll { $0.path == path }
                    } else {
                        batch.append(url)
                    }
                }
                return
            }
            choose(row)
        }
        .onChange(of: batch) { _, urls in
            if urls.count > 1 {
                UninstallTargets.choose(urls, preferences: preferences, store: store)
            } else if let only = urls.first {
                selection = .application(path: only.path)
                choose(selection)
            } else {
                choose(selection)
            }
        }
        // The bundle may have been put back or trashed in Finder.
        .onChange(of: index.applications.map(\.url.path)) { _, _ in
            choose(selection)
        }
        // The application may have quit or started, which changes whether its bundle can move.
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications)) { applications in
            rereadIfRunningChanged(applications)
        }
        .onChange(of: chosenURL) { _, _ in chosenIsRunning = nil }
    }

    private func rereadIfRunningChanged(_ applications: [NSRunningApplication]) {
        guard let chosenURL else { return }
        let isRunning = !ApplicationQuitter.runningApplications(under: chosenURL, among: applications).isEmpty
        defer { chosenIsRunning = isRunning }
        guard let previous = chosenIsRunning, previous != isRunning else { return }
        Task { await store.remeasure(ScanModule.uninstaller.id) }
    }

    private var isBatch: Bool { batch.count > 1 }

    private func choose(_ row: UninstallerRow?) {
        guard case .application(let path) = row else { return }
        UninstallTargets.choose(URL(fileURLWithPath: path), preferences: preferences, store: store)
    }

    @ViewBuilder
    private var detail: some View {
        if isBatch {
            UninstallBatchDetail(urls: batch, module: module) { batch = [] }
        } else {
            singleDetail
        }
    }

    @ViewBuilder
    private var singleDetail: some View {
        switch selection {
        case .leftovers:
            LeftoversDetail(module: module, groups: leftoverGroups, onOpenAccess: onOpenAccess)
        case .application(let path):
            ApplicationDetail(
                url: URL(fileURLWithPath: path),
                module: chosenURL?.path == path ? module : nil,
                onOpenLeftovers: { selection = .leftovers }
            )
        case nil:
            ContentUnavailableView {
                Label(L("uninstall.pick.title"), systemImage: "hand.point.left")
            } description: {
                Text(L("uninstall.target.empty"))
            }
        }
    }

    private func chooseElsewhere() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L("uninstall.target.choose")
        panel.message = L("uninstall.target.choose.prompt")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        selection = .application(path: url.path)
    }
}

private struct ApplicationDetail: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    let url: URL
    let module: CleanerStore.Module?
    let onOpenLeftovers: () -> Void

    @State private var quitState: QuitState = .idle
    @State private var uninstallsAfterQuit = false

    private enum QuitState: Equatable {
        case idle
        case quitting
        case failed(ApplicationQuitter.Outcome)
    }

    private var column: ApplicationColumn {
        ApplicationColumn.make(module: module, groups: module.map { store.groups(in: $0) } ?? [])
    }

    private var items: [CleanupItem] { Self.items(of: column) }

    private static func items(of column: ApplicationColumn) -> [CleanupItem] {
        guard case .rows(let groups, let notes) = column else { return [] }
        return groups.flatMap(\.items) + notes.filter { $0.id != ApplicationColumn.cachesNoteID }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    switch column {
                    case .measuring:
                        HStack(spacing: 8) {
                            Text(L("uninstall.action.measuring"))
                            if let module { RunningCount(module: module) }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                    case .rows(let groups, let notes):
                        if isHeldOpen {
                            runningBanner
                        }
                        if let module {
                            ForEach(groups) { group in
                                GroupCard(module: module, group: group)
                            }
                        }
                        NotesList(notes: notes.filter { $0.id != ApplicationColumn.cachesNoteID })
                        cachesPointer
                    case .nothingRemovable(let notes, let hasLeftovers):
                        nothingRemovable(notes: notes, hasLeftovers: hasLeftovers)
                    }
                }
                .pageContent(underRule: true)
            }
            if case .nothingRemovable = column {
                EmptyView()
            } else {
                CleanupBar(
                    selection: store.selectionCount(of: items),
                    promise: store.cleanupPromise(of: items),
                    verb: isHeldOpen ? .quitAndUninstall : .uninstall,
                    isEnabled: !isMeasuring && !store.isCleaning && quitState != .quitting
                ) {
                    if isHeldOpen {
                        Task { await quitThenUninstall() }
                    } else {
                        store.planCleanup(of: items)
                    }
                }
            }
        }
        .onChange(of: url) { _, _ in
            quitState = .idle
            uninstallsAfterQuit = false
        }
        .onChange(of: isHeldOpen) { _, _ in
            if quitState != .quitting { quitState = .idle }
        }
    }

    private var isMeasuring: Bool {
        if case .measuring = column { return true }
        return false
    }

    private func nothingRemovable(notes: [CleanupItem], hasLeftovers: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(Brand.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("uninstall.gone.headline", url.deletingPathExtension().lastPathComponent))
                        .font(.callout.weight(.semibold))
                    Text(L("uninstall.gone.nothing"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            NotesList(notes: notes)

            HStack(spacing: 10) {
                if hasLeftovers {
                    Button(L("uninstall.leftovers.open"), action: onOpenLeftovers)
                }
                Button(L("uninstall.caches.open"), action: openCaches)
            }
        }
    }

    /// Only the cache folder named after the identifier is searched, and the text says so.
    private var cachesPointer: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.tertiary)
            Text(L("uninstall.caches.pointer"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L("uninstall.caches.open"), action: openCaches)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Brand.accent)
        }
        .padding(.top, 4)
    }

    private func openCaches() {
        windowState.open(moduleID: ScanModule.cache.id, groupID: CacheGroup.systemCaches)
    }

    private var isHeldOpen: Bool {
        items.contains { item in
            item.preconditions.contains { precondition in
                guard case .nothingRunningUnder = precondition.check else { return false }
                return !precondition.isSatisfied
            }
        }
    }

    private var runningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: quitState == .quitting ? "hourglass" : "exclamationmark.circle")
                .foregroundStyle(Brand.attention)
            Text(runningSentence)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            switch quitState {
            case .idle:
                Button(L("uninstall.quit")) { Task { await quit(force: false) } }
            case .failed(.stillRunning):
                Button(L("uninstall.quit.force")) { Task { await forceQuit() } }
            case .quitting, .failed:
                EmptyView()
            }
        }
        .font(.callout)
        .padding(14)
        .background(Brand.attentionWash, in: Brand.card)
    }

    private var runningSentence: String {
        let name = url.deletingPathExtension().lastPathComponent
        switch quitState {
        case .idle, .failed(.quit): return L("uninstall.running", name)
        case .quitting: return L("uninstall.quitting", name)
        case .failed(.stillRunning(let process)): return L("uninstall.quit.still_running", process)
        case .failed(.notPermitted(let process)): return L("uninstall.quit.not_permitted", process)
        }
    }

    @discardableResult
    private func quit(force: Bool) async -> Bool {
        quitState = .quitting
        let outcome = await ApplicationQuitter.quit(url, force: force)
        guard outcome == .quit else {
            quitState = .failed(outcome)
            return false
        }
        quitState = .idle
        await store.remeasureAndWait(ScanModule.uninstaller.id)
        return true
    }

    private func quitThenUninstall() async {
        uninstallsAfterQuit = true
        guard await quit(force: false) else { return }
        planFreshReading()
    }

    private func forceQuit() async {
        guard await quit(force: true), uninstallsAfterQuit else { return }
        planFreshReading()
    }

    private func planFreshReading() {
        uninstallsAfterQuit = false
        guard let fresh = store.modules.first(where: { $0.id == ScanModule.uninstaller.id }) else { return }
        store.planCleanup(of: Self.items(of: ApplicationColumn.make(module: fresh, groups: store.groups(in: fresh))))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.title3.weight(.semibold))
                Text(facts)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if FileManager.default.fileExists(atPath: url.path) {
                Button(L("uninstall.reveal")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
            }
        }
    }

    private var facts: String {
        let info = Bundle(url: url)?.infoDictionary
        let parts: [String?] = [
            info?["CFBundleIdentifier"] as? String,
            (info?["CFBundleShortVersionString"] as? String).map { L("uninstall.version", $0) },
            url.deletingLastPathComponent().path,
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

private struct LeftoversDetail: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module?
    let groups: [CleanerStore.Group]
    let onOpenAccess: () -> Void

    private var items: [CleanupItem] {
        groups.filter { $0.id == UninstallGroup.leftovers }.flatMap(\.items)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("uninstall.leftovers.title"))
                            .font(.title3.weight(.semibold))
                        Text(L("uninstall.leftovers.detail"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let module {
                        ModuleGroupsList(
                            module: module,
                            groups: groups,
                            compact: true,
                            onOpenAccess: onOpenAccess
                        )
                    }
                }
                .pageContent(underRule: true)
            }
            CleanupBar(
                selection: store.selectionCount(of: items),
                promise: store.cleanupPromise(of: items),
                isEnabled: module?.state == .ready && !store.isCleaning
            ) {
                store.planCleanup(of: items)
            }
        }
    }
}

@MainActor
enum UninstallTargets {
    static func choose(_ urls: [URL], preferences: Preferences, store: CleanerStore) {
        let before = preferences.uninstallTargets.map(PathIdentity.location)
        preferences.chooseUninstallTargets(urls)
        guard preferences.uninstallTargets.map(PathIdentity.location) != before else { return }
        Task { await store.remeasure(ScanModule.uninstaller.id) }
    }

    static func choose(_ url: URL, preferences: Preferences, store: CleanerStore) {
        guard url.pathExtension == "app" else { return }
        let wasChosen = preferences.uninstallTargets.map(PathIdentity.location)
            == [PathIdentity.location(url)]
        let identities = preferences.rememberedIdentifiers(for: url)
        preferences.chooseUninstallTarget(url)
        guard needsReading(
            module: store.modules.first { $0.id == ScanModule.uninstaller.id },
            wasChosen: wasChosen,
            identitiesChanged: preferences.rememberedIdentifiers(for: url) != identities,
            bundleIsThere: FileManager.default.fileExists(atPath: url.path)
        ) else { return }
        Task { await store.remeasure(ScanModule.uninstaller.id) }
    }

    static func needsReading(
        module: CleanerStore.Module?,
        wasChosen: Bool,
        identitiesChanged: Bool,
        bundleIsThere: Bool
    ) -> Bool {
        guard wasChosen, !identitiesChanged, let module else { return true }
        switch module.state {
        case .scanning: return false
        case .ready: return module.items.contains(where: UninstallerCleaner.isBundleRow) != bundleIsThere
        case .unavailable, .needsPermission, .stopped: return true
        }
    }
}

private struct UninstallDropTarget: ViewModifier {
    let onDrop: (URL) -> Void

    @State private var isTargeted = false
    @State private var refusedDrop = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    Rectangle()
                        .strokeBorder(Brand.accentStroke, lineWidth: 2)
                        .background(Brand.accentWash)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if refusedDrop {
                    Label(L("uninstall.target.refused"), systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(Brand.attention)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Brand.attentionWash, in: Brand.card)
                        .padding(.top, 12)
                        .transition(.opacity)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let url = urls.first { $0.pathExtension == "app" }
                withAnimation(Brand.snap) { refusedDrop = url == nil }
                guard let url else { return false }
                onDrop(url)
                return true
            } isTargeted: { targeted in
                withAnimation(Brand.snap) {
                    isTargeted = targeted
                    if targeted { refusedDrop = false }
                }
            }
            .task(id: refusedDrop) {
                guard refusedDrop else { return }
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                withAnimation(Brand.snap) { refusedDrop = false }
            }
    }
}

extension View {
    func uninstallDropTarget(onDrop: @escaping (URL) -> Void) -> some View {
        modifier(UninstallDropTarget(onDrop: onDrop))
    }
}

struct NotesList: View {
    let notes: [CleanupItem]

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("uninstall.notes.title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title)
                                .font(.callout)
                            if let warning = note.displayedWarning {
                                Text(warning)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .help(warning)
                            }
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}
