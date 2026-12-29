import AppKit
import CleanerKit
import SwiftUI

struct DiskMapModuleView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(Preferences.self) private var preferences
    let module: CleanerStore.Module
    let onOpenGroup: (String, String?) -> Void
    let onOpenAccess: () -> Void

    @State private var model = DiskMapModel()
    @State private var handover: DiskMapHandover?
    @State private var isShowingOmissions = false

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                page
                ScrollView { page }
            }

            actionBar
        }
        .task(id: model.rootID) { await follow() }
        .onChange(of: model.selectedID, initial: true) { _, _ in readHandover() }
        .onChange(of: store.modules.map(\.state)) { _, _ in readHandover() }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            trail
            map
            selection
            trashNote
            footnotes
        }
        .pageContent(underRule: true)
    }

    private func readHandover() {
        guard let url = model.selectedNode?.url else {
            handover = nil
            return
        }
        handover = DiskMapHandover.owner(of: url, in: store.modules)
    }

    private func follow() async {
        if model.startsOnAppearing(entersProtectedFolders: preferences.scansProtectedFolders) {
            model.start(entersProtectedFolders: preferences.scansProtectedFolders)
        }
        while !Task.isCancelled {
            model.read()
            do {
                try await Task.sleep(for: .seconds(Brand.mapRefreshInterval))
            } catch {
                return
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                rootPicker
                state
            }

            Spacer(minLength: 0)

            if let tree = model.tree {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(tree.allocatedBytes.formattedBytes)
                        .font(.system(size: Brand.figureSize, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tree.isComplete ? L("map.total") : L("map.total.sofar"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let available = store.availableBytes {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(available.formattedBytes)
                        .font(.title3.weight(.medium))
                    Text(L("ui.free_now"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(Brand.cardInset)
        .frame(maxWidth: .infinity)
        .cardSurface()
    }

    private var rootPicker: some View {
        Menu {
            ForEach(model.roots) { root in
                Button {
                    model.select(root)
                } label: {
                    Label(root.name, systemImage: Self.symbol(of: root.kind))
                }
            }
            Divider()
            Button(L("map.choose"), action: chooseRoot)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.root.map { Self.symbol(of: $0.kind) } ?? "folder")
                Text(model.root?.name ?? L("map.root.home"))
                    .font(.headline)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private static func symbol(of kind: DiskMapRoot.Kind) -> String {
        switch kind {
        case .home: return "house"
        case .volume: return "externaldrive"
        case .personalFolder, .chosen: return "folder"
        }
    }

    @ViewBuilder
    private var state: some View {
        if model.isWalking {
            HStack(spacing: 8) {
                if let counted = model.tree?.filesCounted, counted > 0 {
                    Text(L("map.files", counted))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.accent)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    caption(L("map.state.walking"))
                }
            }
        } else if let tree = model.tree, !tree.isComplete {
            caption(L("map.state.partial"))
        } else if let root = model.root {
            caption(root.url.path.displayedFilePath)
        }
    }

    // MARK: - Where we are

    private var trail: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                crumb(model.root?.name ?? model.tree?.root.name ?? "", depth: 0)
                ForEach(Array((model.focused?.names ?? []).enumerated()), id: \.offset) { index, name in
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    crumb(name, depth: index + 1)
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 20)
    }

    private func crumb(_ name: String, depth: Int) -> some View {
        let isHere = depth == (model.focused?.names.count ?? 0)
        return Button {
            model.jump(toDepth: depth)
        } label: {
            Text(name)
                .font(.callout)
                .fontWeight(isHere ? .semibold : .regular)
                .foregroundStyle(isHere ? .primary : .secondary)
        }
        .buttonStyle(.plain)
        .disabled(isHere)
    }

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("map.choose.prompt")
        panel.message = L("map.choose.message")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.adopt(chosen: url)
    }

    // MARK: - The map

    @ViewBuilder
    private var map: some View {
        if let focused = model.focused, !focused.node.children.isEmpty {
            GeometryReader { geometry in
                let children = focused.node.children
                let slices = TreemapLayout.slices(
                    of: children.map(\.allocatedBytes),
                    in: CGRect(origin: .zero, size: geometry.size)
                )
                ZStack(alignment: .topLeading) {
                    ForEach(slices) { slice in
                        tile(children[slice.index], in: slice.rect, hue: slice.index)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(minHeight: Brand.mapMinimumHeight, maxHeight: .infinity)
            .animation(Brand.settle, value: model.focus)
        } else {
            emptyMap
                .frame(maxWidth: .infinity, minHeight: Brand.mapMinimumHeight, maxHeight: .infinity)
                .cardSurface()
        }
    }

    private func tile(_ node: DiskMapNode, in rect: CGRect, hue: Int) -> some View {
        let isSelected = model.selectedID == node.id
        let isGone = model.isTrashed(node)
        return Brand.control
            .fill(fill(of: node, hue: hue))
            .overlay(alignment: .topLeading) { label(of: node, in: rect) }
            .opacity(isGone ? Brand.mapTrashedSlice : 1)
            .overlay {
                if isSelected {
                    Brand.control.strokeBorder(Brand.accent, lineWidth: Brand.mapSelectionWidth)
                }
            }
            .frame(
                width: max(0, rect.width - Brand.mapGap),
                height: max(0, rect.height - Brand.mapGap)
            )
            .position(x: rect.midX, y: rect.midY)
            .contentShape(Rectangle())
            .onTapGesture { model.open(node) }
            .help(help(of: node))
            .accessibilityLabel(title(of: node))
            .accessibilityValue(node.allocatedBytes.formattedBytes)
    }

    private func fill(of node: DiskMapNode, hue: Int) -> Color {
        if case .rest = node.kind { return Brand.mapRestFill }
        return Brand.mapSlice(hue)
    }

    @ViewBuilder
    private func label(of node: DiskMapNode, in rect: CGRect) -> some View {
        if rect.width >= Brand.mapLabelMinimumWidth, rect.height >= Brand.mapLabelMinimumHeight {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title(of: node))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if node.isEnterable {
                        Image(systemName: "chevron.forward.circle")
                            .font(.caption2)
                    }
                }
                Text(node.allocatedBytes.formattedBytes)
                    .font(.caption2)
                    .monospacedDigit()
            }
            .foregroundStyle(labelColour(of: node))
            .padding(7)
        }
    }

    private func labelColour(of node: DiskMapNode) -> Color {
        if case .rest = node.kind { return Brand.mapRestLabel }
        return Brand.mapLabel
    }

    private static let restingSymbolName = "square.grid.2x2"

    @ViewBuilder
    private var emptyMap: some View {
        if model.isWalking {
            ContentUnavailableView {
                Label(L("map.state.walking"), systemImage: Self.restingSymbolName)
            } description: {
                Text(L("map.state.idle.detail"))
            }
        } else if model.tree != nil {
            ContentUnavailableView {
                Label(L("map.empty.title"), systemImage: "square.dashed")
            } description: {
                Text(L("map.empty.body"))
            }
        } else {
            ContentUnavailableView {
                Label(L("map.state.idle"), systemImage: Self.restingSymbolName)
            } description: {
                Text(gatedRootWaiting ? L("map.state.gated.detail") : L("map.state.idle.detail"))
            } actions: {
                Button(L("map.action.start")) {
                    model.start(entersProtectedFolders: preferences.scansProtectedFolders)
                }
                .disabled(!model.canStart)
            }
        }
    }

    private var gatedRootWaiting: Bool {
        guard let root = model.root else { return false }
        return root.isGated && !preferences.scansProtectedFolders
    }

    // MARK: - What is selected

    @ViewBuilder
    private var trashNote: some View {
        if let note = model.trashNote {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                switch note {
                case .gone(let name):
                    Text(L("map.trash.gone", name))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(L("map.trash.stale"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .refused(let reason):
                    Text(L("map.trash.refused", reason))
                        .font(.caption)
                        .foregroundStyle(Brand.failure)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }
    }

    private var selection: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let node = model.selectedNode {
                    Text(title(of: node))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail(of: node))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(L("map.selection.none"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    BlankLine(font: .caption) { EmptyView() }
                }
            }

            Spacer(minLength: 0)

            if let node = model.selectedNode {
                actions(for: node)
            }
        }
        .padding(Brand.cardInset)
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(Brand.cardFill, in: Brand.card)
        .overlay(Brand.card.strokeBorder(model.selectedNode == nil ? Brand.cardStroke : Brand.accentStroke))
    }

    @ViewBuilder
    private func actions(for node: DiskMapNode) -> some View {
        HStack(spacing: 8) {
            if node.isEnterable {
                Button(L("map.enter")) { model.enter(node) }
            }
            if let url = node.url {
                Button(L("map.reveal")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            if model.canTrash(node) {
                Button(L("map.action.trash")) { model.trash(node) }
                    .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            }
            if let handover {
                Button(L("map.handover.open", handover.moduleTitle)) {
                    onOpenGroup(handover.moduleID, handover.groupID)
                }
                .help(handover.itemTitle)
            } else if node.url != nil {
                Text(L("map.handover.none"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 220, alignment: .trailing)
            }
        }
        .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
    }

    // MARK: - What did not make it in

    @ViewBuilder
    private var footnotes: some View {
        if let tree = model.tree {
            VStack(alignment: .leading, spacing: 6) {
                caption(L("map.files", tree.filesCounted))
                    .help(countingNotes(of: tree))
                omissions(in: tree)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func omissions(in tree: DiskMapTree) -> some View {
        let listed = Array(tree.omissions.prefix(Self.listedOmissions))
        if !listed.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(Brand.snap) { isShowingOmissions.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Label(L("map.omissions.title"), systemImage: "eye.slash")
                        Text(tree.unreadableCount.formatted())
                            .monospacedDigit()
                        Image(systemName: "chevron.forward")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(isShowingOmissions ? Brand.disclosureTurn : 0))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isShowingOmissions {
                    omissionList(listed, in: tree)
                }
            }
        }
    }

    @ViewBuilder
    private func omissionList(_ listed: [DiskMapOmission], in tree: DiskMapTree) -> some View {
        ForEach(listed) { omission in
            HStack(spacing: 6) {
                Text(omission.url.path.displayedFilePath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(reason(of: omission))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
        }
        if tree.unreadableCount > listed.count {
            HStack(spacing: 8) {
                Text(L("ui.unreadable_roots", tree.unreadableCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(L("access.open"), action: onOpenAccess)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private func countingNotes(of tree: DiskMapTree) -> String {
        var notes: [String] = []
        if tree.countedOnceFiles > 0 { notes.append(L("map.counted_once", tree.countedOnceFiles)) }
        if tree.datalessFiles > 0 { notes.append(L("map.dataless", tree.datalessFiles)) }
        return notes.joined(separator: "\n")
    }

    private static let listedOmissions = 6

    private func reason(of omission: DiskMapOmission) -> String {
        switch omission.reason {
        case .privacyChoice: return L("map.omission.privacy")
        case .denied: return L("map.omission.denied")
        }
    }

    // MARK: - The bar along the bottom

    private var actionBar: some View {
        HStack(spacing: 12) {
            if module.state == .scanning {
                BlankLine { EmptyView() }
            } else {
                Text(L("ui.item_count", module.displayedItemCount))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if model.isWalking {
                Button(L("map.action.stop")) { model.stop() }
                    .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            } else {
                Button(model.tree == nil ? L("map.action.start") : L("map.action.again")) {
                    model.start(entersProtectedFolders: preferences.scansProtectedFolders)
                }
                .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
                .disabled(!model.canStart)
            }
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .background(.bar)
    }

    // MARK: - Words

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func title(of node: DiskMapNode) -> String {
        if case .rest(let items) = node.kind { return L("map.kind.rest", items) }
        return node.name
    }

    private func detail(of node: DiskMapNode) -> String {
        var parts: [String] = []
        if let url = node.url { parts.append(url.path.displayedFilePath) }
        if let share = share(of: node) { parts.append(share) }
        switch node.kind {
        case .package: parts.append(L("map.kind.package"))
        case .folded: parts.append(L("map.kind.folded"))
        case .rest(let items): parts.append(L("map.kind.rest.detail", items))
        case .directory, .file: break
        }
        return parts.joined(separator: " · ")
    }

    private func share(of node: DiskMapNode) -> String? {
        guard let parent = model.focused?.node, parent.allocatedBytes > 0 else { return nil }
        let fraction = Double(node.allocatedBytes) / Double(parent.allocatedBytes)
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = fraction < 0.1 ? 1 : 0
        guard let formatted = formatter.string(from: NSNumber(value: fraction)) else { return nil }
        return L("map.share", formatted)
    }

    private func help(of node: DiskMapNode) -> String {
        [title(of: node), node.allocatedBytes.formattedBytes].joined(separator: " · ")
    }
}
