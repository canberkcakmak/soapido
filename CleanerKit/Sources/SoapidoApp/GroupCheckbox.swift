import AppKit
import SwiftUI

enum GroupSelection {
    case none
    case partial
    case all

    init(selected: Int, of selectable: Int) {
        if selectable == 0 || selected == 0 {
            self = .none
        } else if selected >= selectable {
            self = .all
        } else {
            self = .partial
        }
    }

    var selectsEverythingWhenPressed: Bool { self != .all }

    var controlState: NSControl.StateValue {
        switch self {
        case .none: return .off
        case .partial: return .mixed
        case .all: return .on
        }
    }
}

struct GroupCheckbox: NSViewRepresentable {
    let selection: GroupSelection
    let accessibilityLabel: String
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "",
            target: context.coordinator,
            action: #selector(Coordinator.press(_:))
        )
        button.allowsMixedState = true
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.selection = selection
        context.coordinator.onChange = onChange
        button.state = selection.controlState
        button.setAccessibilityLabel(accessibilityLabel)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: selection, onChange: onChange)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: GroupSelection
        var onChange: (Bool) -> Void

        init(selection: GroupSelection, onChange: @escaping (Bool) -> Void) {
            self.selection = selection
            self.onChange = onChange
        }

        @objc func press(_ sender: NSButton) {
            let wanted = selection.selectsEverythingWhenPressed
            onChange(wanted)
            sender.state = wanted ? .on : .off
        }
    }
}
