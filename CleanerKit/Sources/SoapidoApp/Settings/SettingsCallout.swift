import CleanerKit
import SwiftUI

struct SettingsCallout<Action: View>: View {
    let tier: RiskTier
    let text: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tier.symbolName)
                .foregroundStyle(tier.tint)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action()
        }
        .padding(12)
        .background(Brand.cardFill, in: Brand.card)
        .overlay(Brand.card.strokeBorder(Brand.cardStroke, lineWidth: Brand.hairline))
    }
}

extension SettingsCallout where Action == EmptyView {
    init(tier: RiskTier, text: String) {
        self.init(tier: tier, text: text) { EmptyView() }
    }
}
