import SwiftUI

struct FocusScrollView<Content: View>: View {
    @Environment(WindowState.self) private var windowState
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .id(ScreenFocus.top.anchor)
            }
            .onAppear { scroll(proxy) }
            .onChange(of: windowState.focus) { _, _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let focus = windowState.focus else { return }
        DispatchQueue.main.async {
            withAnimation(Brand.settle) {
                proxy.scrollTo(ScreenFocus(moduleID: focus.moduleID).anchor, anchor: .top)
                proxy.scrollTo(focus.anchor, anchor: .top)
            }
            windowState.focus = nil
        }
    }
}
