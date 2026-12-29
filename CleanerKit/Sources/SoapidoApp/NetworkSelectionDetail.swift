import CleanerKit
import SwiftUI

struct NetworkSelectionDetail: View {
    let selection: NetworkSelection
    let applications: [NetworkModel.Application]
    let layout: NetworkFlowLayout
    let onSelect: (NetworkSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch selection {
            case .application(let id):
                if let application = applications.first(where: { $0.id == id }) {
                    ApplicationDetail(application: application)
                }
            case .company(let name):
                CompanyDetail(name: name, applications: applications)
            case .flow(let id, let company):
                if let application = applications.first(where: { $0.id == id }),
                   let destination = application.destinations.first(where: { $0.id == company }) {
                    FlowDetail(application: application, destination: destination)
                }
            case .otherApplications:
                GatheredDetail(
                    title: L("network.other.applications"),
                    entries: otherApplications.map { application in
                        GatheredDetail.Entry(
                            id: application.id,
                            row: DetailRow(
                                title: application.name,
                                bundlePath: application.bundlePath,
                                bytesIn: application.bytesIn,
                                bytesOut: application.bytesOut,
                                note: application.destinations.prefix(3).map(\.id).joined(separator: " · ")
                            ),
                            opens: .application(application.id)
                        )
                    },
                    onSelect: onSelect
                )
            case .otherCompanies:
                GatheredDetail(
                    title: L("network.other.companies"),
                    entries: otherCompanies.map { company in
                        GatheredDetail.Entry(
                            id: company.id,
                            row: DetailRow(
                                title: company.id,
                                bundlePath: nil,
                                bytesIn: company.bytesIn,
                                bytesOut: company.bytesOut,
                                note: L("network.detail.connection_count", company.connections)
                            ),
                            opens: .company(company.id)
                        )
                    },
                    onSelect: onSelect
                )
            }
        }
    }
}

extension NetworkSelectionDetail {
    private var otherApplications: [NetworkModel.Application] {
        let shown = Set(layout.left.filter { !$0.isOther }.map(\.id))
        return applications.filter { $0.openBytes > 0 && !shown.contains($0.id) }
    }

    private var otherCompanies: [NetworkModel.Destination] {
        let named = Set(layout.right.filter { !$0.isOther }.map(\.id))
        var companies: [String: NetworkModel.Destination] = [:]
        for destination in applications.flatMap(\.destinations) where !named.contains(destination.id) {
            var company = companies[destination.id] ?? NetworkModel.Destination(id: destination.id)
            company.bytesIn += destination.bytesIn
            company.bytesOut += destination.bytesOut
            company.connections += destination.connections
            companies[destination.id] = company
        }
        return companies.values.sorted { $0.bytes > $1.bytes }
    }
}

private struct GatheredDetail: View {
    struct Entry: Identifiable {
        let id: String
        let row: DetailRow
        let opens: NetworkSelection
    }

    let title: String
    let entries: [Entry]
    let onSelect: (NetworkSelection) -> Void

    var body: some View {
        DetailHeader(title: title, bundlePath: nil, chip: nil)
        DetailScroll {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(entries) { entry in
                    Button {
                        onSelect(entry.opens)
                    } label: {
                        entry.row.singleTarget()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ApplicationDetail: View {
    let application: NetworkModel.Application

    var body: some View {
        DetailHeader(title: application.name, bundlePath: application.bundlePath, chip: application.aiChip)
        DetailFigures(rateIn: application.rateIn, rateOut: application.rateOut, bytesIn: application.bytesIn, bytesOut: application.bytesOut)
        MonoLabel(text: L("network.detail.companies"), tint: .secondary)
        DetailScroll {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(application.destinations) { destination in
                    EndpointAccordion(
                        row: DetailRow(
                            title: destination.id,
                            bundlePath: nil,
                            bytesIn: destination.bytesIn,
                            bytesOut: destination.bytesOut,
                            note: L("network.detail.connection_count", destination.connections)
                        ),
                        endpoints: destination.endpoints
                    )
                }
            }
        }
    }
}

private struct CompanyDetail: View {
    let name: String
    let applications: [NetworkModel.Application]

    private var talking: [(application: NetworkModel.Application, destination: NetworkModel.Destination)] {
        applications.compactMap { application in
            application.destinations.first { $0.id == name }.map { (application, $0) }
        }
    }

    var body: some View {
        let talking = talking
        DetailHeader(title: name, bundlePath: nil, chip: nil)
        DetailFigures(
            rateIn: talking.reduce(0) { $0 + $1.destination.rateIn },
            rateOut: talking.reduce(0) { $0 + $1.destination.rateOut },
            bytesIn: talking.reduce(0) { $0 + $1.destination.bytesIn },
            bytesOut: talking.reduce(0) { $0 + $1.destination.bytesOut }
        )
        MonoLabel(text: L("network.detail.applications"), tint: .secondary)
        DetailScroll {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(talking, id: \.application.id) { entry in
                    EndpointAccordion(
                        row: DetailRow(
                            title: entry.application.name,
                            bundlePath: entry.application.bundlePath,
                            bytesIn: entry.destination.bytesIn,
                            bytesOut: entry.destination.bytesOut,
                            note: L("network.detail.connection_count", entry.destination.connections)
                        ),
                        endpoints: entry.destination.endpoints
                    )
                }
            }
        }
    }
}

private struct FlowDetail: View {
    let application: NetworkModel.Application
    let destination: NetworkModel.Destination

    var body: some View {
        DetailHeader(
            title: L("network.detail.flow.title", application.name, destination.id),
            bundlePath: application.bundlePath,
            chip: application.aiChip
        )
        DetailFigures(
            rateIn: destination.rateIn,
            rateOut: destination.rateOut,
            bytesIn: destination.bytesIn,
            bytesOut: destination.bytesOut
        )
        MonoLabel(text: L("network.detail.endpoints"), tint: .secondary)
        DetailScroll {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(destination.endpoints) { endpoint in
                    EndpointRow(endpoint: endpoint)
                }
            }
        }
    }
}

private struct EndpointAccordion: View {
    let row: DetailRow
    let endpoints: [NetworkModel.Endpoint]

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(Brand.snap) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? Brand.disclosureTurn : 0))
                        .frame(width: 10)
                    row
                }
                .singleTarget()
            }
            .buttonStyle(.plain)
            .help(isExpanded ? L("network.detail.endpoints.hide") : L("network.detail.endpoints.show"))
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(endpoints) { endpoint in
                        EndpointRow(endpoint: endpoint)
                    }
                }
                .padding(.leading, 16)
                .transition(.opacity)
            }
        }
    }
}

private struct EndpointRow: View {
    let endpoint: NetworkModel.Endpoint

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(endpoint.address)
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 6)
                Text(L("network.detail.bytes", endpoint.bytesIn.formattedBytes, endpoint.bytesOut.formattedBytes))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            Text(detail)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private var detail: String {
        var parts = [L("network.endpoint.port", Int(endpoint.port))]
        if let service = NetworkService.name(forPort: endpoint.port) { parts.append(service) }
        if endpoint.connections > 1 { parts.append(L("network.detail.connection_count", endpoint.connections)) }
        return parts.joined(separator: " · ")
    }
}

private struct DetailHeader: View {
    let title: String
    let bundlePath: String?
    let chip: String?

    var body: some View {
        SideDetailHeader(title: title) {
            if let bundlePath {
                AppIcon(bundlePath: bundlePath, size: 26)
            }
        } below: {
            if let chip {
                MonoChip(text: chip, tint: Brand.accent)
            }
        }
    }
}

private struct DetailFigures: View {
    let rateIn: Double
    let rateOut: Double
    let bytesIn: Int64
    let bytesOut: Int64

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                MonoLabel(text: L("network.detail.now"), tint: .secondary)
                Text(RateText.pair(inbound: rateIn, outbound: rateOut))
            }
            GridRow {
                MonoLabel(text: L("network.detail.total"), tint: .secondary)
                Text(L("network.detail.bytes", bytesIn.formattedBytes, bytesOut.formattedBytes))
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .monospacedDigit()
    }
}

private struct DetailRow: View {
    let title: String
    let bundlePath: String?
    let bytesIn: Int64
    let bytesOut: Int64
    let note: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let bundlePath {
                AppIcon(bundlePath: bundlePath, size: 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(note)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 6)
            Text(L("network.detail.bytes", bytesIn.formattedBytes, bytesOut.formattedBytes))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}
