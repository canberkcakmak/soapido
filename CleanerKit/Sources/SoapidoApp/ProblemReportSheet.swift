import CleanerKit
import SwiftUI

struct ProblemReportSheet: View {
    @Environment(CleanerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model = ProblemReportModel()

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 14) {
            Text(L("report.title"))
                .font(.system(size: 20, weight: .semibold))
            Text(L("report.intro"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $model.message)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 84)
                .overlay(alignment: .topLeading) {
                    if model.message.isEmpty {
                        Text(L("report.description.placeholder"))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .cardSurface()

            VStack(alignment: .leading, spacing: 4) {
                MonoLabel(text: L("report.contents"), symbol: "doc.text", tint: .secondary)
                Text(L("report.contents.detail", SoapidoLogs.hours, CrashReports.days))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            preview

            if let line = statusLine {
                Text(line.text)
                    .font(.caption)
                    .foregroundStyle(line.isFailure ? Brand.failure : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Spacer()
                Button(model.handoff == nil ? L("plan.cancel") : L("result.close")) { dismiss() }
                    .buttonStyle(SecondaryCapsuleStyle())
                Button(L("report.send")) { model.send() }
                    .buttonStyle(PrimaryCapsuleStyle())
                    .disabled(model.report == nil)
            }
        }
        .padding(Brand.gutter)
        .frame(width: 620, height: 600)
        .background(Brand.canvas)
        .task { await model.collect(store: store) }
    }

    private var preview: some View {
        ReadOnlyTextView(text: model.report ?? model.factLines + "\n\n" + L("report.collecting"))
            .frame(maxHeight: .infinity)
            .cardSurface()
    }

    private var statusLine: (text: String, isFailure: Bool)? {
        if let failure = model.failure { return (failure, true) }
        switch model.handoff {
        case .mailOpened: return (L("report.mail_opened"), false)
        case .revealed: return (L("report.revealed", ProblemReportModel.supportAddress), false)
        case nil: return nil
        }
    }
}

struct ReportProblemButton: View {
    let store: CleanerStore
    let windowState: WindowState

    var body: some View {
        Button(L("report.open")) { windowState.presentReport() }
            .disabled(store.isCleanupPresented)
    }
}
