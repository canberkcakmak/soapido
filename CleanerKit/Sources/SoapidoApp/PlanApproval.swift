import CleanerKit
import SwiftUI

struct RemovalMethodPicker: View {
    @Environment(CleanerStore.self) private var store
    let plan: RemovalPlan

    var body: some View {
        if plan.movesAnythingToTheTrash || plan.deletesAnythingPermanently {
            Picker(L("plan.method"), selection: Binding(
                get: { store.plannedMethod },
                set: { store.replanCleanup(using: $0) }
            )) {
                ForEach(RemovalPreference.allCases, id: \.self) { preference in
                    Text(preference.label).tag(preference)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(store.isCleaning)
        }
    }
}

struct TypedConfirmationField: View {
    let plan: RemovalPlan
    @Binding var typed: String

    var body: some View {
        if plan.requiresTypedConfirmation {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("plan.confirm_word.prompt.locked", plan.lockedCount, L("plan.confirm_word")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(L("plan.confirm_word"), text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
        }
    }
}

struct PlanNotes: View {
    let plan: RemovalPlan

    var body: some View {
        if plan.unknownEstimateCount > 0 {
            note(L("plan.estimate.unknown", plan.unknownEstimateCount))
        }
        if plan.movesAnythingToTheTrash {
            note(L("plan.trash.note"))
        }
        if plan.deletesAnythingPermanently {
            note(L("plan.permanent.note"), style: .primary)
        }
        if !plan.skipped.isEmpty {
            note(L("plan.skipped.total", plan.skippedEstimatedBytes.formatted, plan.skipped.count))
        }
    }

    private func note(_ text: String, style: HierarchicalShapeStyle = .secondary) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(style)
            .fixedSize(horizontal: false, vertical: true)
    }
}
