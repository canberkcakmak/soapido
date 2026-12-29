import AppKit
import CleanerKit
import SwiftUI

struct NetworkTabView: View {
    @Environment(NetworkModel.self) private var model
    @State private var selection: NetworkSelection?

    var body: some View {
        TabScaffold(tab: .network, modules: []) {
            FocusScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if model.hasSample, model.failure == nil {
                        rates
                        flow
                        list
                    } else {
                        NetworkStandIn()
                    }
                }
                .pageContent()
            }
        } footer: {
            EmptyView()
        }
        .watchesWhileVisible(start: model.startWatching, stop: model.stopWatching)
    }

    private var rates: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                RateCard(title: L("network.download"), symbol: "arrow.down", rate: model.rateIn, history: model.inHistory)
                RateCard(title: L("network.upload"), symbol: "arrow.up", rate: model.rateOut, history: model.outHistory)
            }
        }
    }

    private var flow: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                MonoLabel(text: L("network.flow.title"), symbol: "point.3.connected.trianglepath.dotted", tint: AppTab.network.tint)
                NetworkFlowDiagram(applications: model.applications, selection: $selection)
            }
        }
    }

    private var listed: [NetworkModel.Application] {
        guard case .company(let name) = selection else { return model.applications }
        return model.applications.filter { application in application.destinations.contains { $0.id == name } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                MonoLabel(text: L("network.apps.title"), symbol: "app.connected.to.app.below.fill", tint: .secondary)
                if case .company(let name) = selection {
                    Button {
                        selection = nil
                    } label: {
                        MonoChip(text: L("network.filter.company", name), tint: AppTab.network.tint)
                    }
                    .buttonStyle(.plain)
                    .help(L("network.filter.clear"))
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(listed.enumerated()), id: \.element.id) { index, application in
                    if index > 0 {
                        Divider().opacity(Brand.quietRuleOpacity)
                    }
                    NetworkApplicationRow(
                        application: application,
                        isSelected: selection?.applicationID == application.id
                    ) {
                        selection = selection == .application(application.id) ? nil : .application(application.id)
                    }
                }
            }
            .padding(.horizontal, Brand.cardInset)
            .padding(.vertical, 4)
            .cardSurface()
        }
    }
}

private struct RateCard: View {
    let title: String
    let symbol: String
    let rate: Double
    let history: [Double]

    var body: some View {
        let text = RateText(bytesPerSecond: Int64(rate))
        Card {
            VStack(alignment: .leading, spacing: 12) {
                MonoLabel(text: title, symbol: symbol, tint: AppTab.network.tint)
                Figure(value: text.figure, unit: text.unit)
                SparkLine(values: history, tint: AppTab.network.tint, filled: true)
                    .frame(height: 30)
            }
        }
    }
}

private struct NetworkApplicationRow: View {
    let application: NetworkModel.Application
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            summary
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .background(isSelected ? Brand.rowSelected : .clear, in: Brand.row)
                .singleTarget()
        }
        .buttonStyle(.plain)
    }

    private var summary: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(application.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let aiChip = application.aiChip {
                        MonoChip(text: aiChip, tint: Brand.accent)
                    }
                }
                Text(destinations)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 3) {
                Text(RateText.pair(inbound: application.rateIn, outbound: application.rateOut))
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
                Text(L("network.row.total", application.bytesIn.formattedBytes, application.bytesOut.formattedBytes))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }

    private var destinations: String {
        guard !application.destinations.isEmpty else { return L("network.row.no_connections") }
        let names = application.destinations.prefix(3).map(\.id)
        let rest = application.destinations.count - names.count
        return rest > 0
            ? L("network.row.destinations.more", names.joined(separator: " · "), rest)
            : names.joined(separator: " · ")
    }

    @ViewBuilder
    private var icon: some View {
        if let bundlePath = application.bundlePath {
            AppIcon(bundlePath: bundlePath, size: 26)
        } else {
            Image(systemName: application.isSystem ? "gearshape.2" : "terminal")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
    }
}

struct NetworkStandIn: View {
    @Environment(NetworkModel.self) private var model

    var body: some View {
        if let failure = model.failure {
            Text(failure)
                .font(.callout)
                .foregroundStyle(Brand.failure)
        } else {
            Text(L("network.waiting"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}
