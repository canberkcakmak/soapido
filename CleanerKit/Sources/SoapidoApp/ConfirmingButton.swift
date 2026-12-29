import AppKit
import CleanerKit
import SwiftUI

struct TwoStepPress: Equatable {
    private(set) var isArmed = false
    private var armedAt: Date?
    let settle: TimeInterval

    init(settle: TimeInterval = NSEvent.doubleClickInterval) {
        self.settle = settle
    }

    mutating func press(at now: Date = Date()) -> Bool {
        guard isArmed, let armedAt else {
            isArmed = true
            armedAt = now
            return false
        }
        guard now.timeIntervalSince(armedAt) >= settle else { return false }
        disarm()
        return true
    }

    mutating func disarm() {
        isArmed = false
        armedAt = nil
    }
}

struct ConfirmingButton<Label: View, Armed: View>: View {
    let action: () -> Void
    @ViewBuilder var label: Label
    @ViewBuilder var armed: Armed

    @State private var presses = TwoStepPress()
    @State private var disarming: Task<Void, Never>?

    var body: some View {
        Button {
            disarming?.cancel()
            let acts = withAnimation(Brand.snap) { presses.press() }
            if acts {
                action()
            } else {
                disarmLater()
            }
        } label: {
            if presses.isArmed { armed } else { label }
        }
        .buttonStyle(.plain)
        .onDisappear {
            disarming?.cancel()
            presses.disarm()
        }
    }

    private func disarmLater() {
        disarming = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(Brand.confirmSeconds))
            } catch {
                return
            }
            withAnimation(Brand.snap) { presses.disarm() }
        }
    }
}

struct ArmedEndChip: View {
    var body: some View {
        MonoChip(text: L("process.end.confirm"), tint: Brand.danger)
    }
}
