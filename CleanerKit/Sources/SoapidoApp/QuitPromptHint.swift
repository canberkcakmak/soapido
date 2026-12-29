import CleanerKit
import SwiftUI

struct QuitPromptHint: View {
    @State private var buttons = QuitPromptButtons.system()

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle")
        }
        .foregroundStyle(.secondary)
    }

    private var text: String {
        guard let buttons else { return L("permission.quit_prompt.generic") }
        return L("permission.quit_prompt", buttons.reopen, buttons.later)
    }
}
