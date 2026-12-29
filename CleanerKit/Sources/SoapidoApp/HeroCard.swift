import CleanerKit
import SwiftUI

struct HeroCard<Ring: View, Details: View, Note: View, Actions: View>: View {
    let label: MonoLabel
    let chips: [String]
    let headline: String
    let caption: String
    var captionTint: Color?
    @ViewBuilder let ring: Ring
    @ViewBuilder let details: Details
    @ViewBuilder let note: Note
    @ViewBuilder let actions: (_ fillsWidth: Bool) -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHead(label: label, chips: chips)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 28) {
                    ring
                    words
                }
                .frame(minWidth: Brand.heroRowWidth, idealWidth: Brand.heroRowWidth, maxWidth: .infinity)
                VStack(spacing: 18) {
                    ring
                    words
                }
            }
        }
        .padding(Brand.cardInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .cardSurface()
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let captionTint {
                        Circle()
                            .fill(captionTint)
                            .frame(width: 7, height: 7)
                    }
                    Text(caption)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                        .minimumScaleFactor(0.8)
                }
            }
            details
                .frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
            note
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions(false) }
                VStack(spacing: 8) { actions(true) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct HeroLine: View {
    let label: String
    let value: String
    var tint: Color?
    var help: String?
    var onOpen: (() -> Void)?

    var body: some View {
        Group {
            if let onOpen {
                Button(action: onOpen) { content.singleTarget() }
                    .buttonStyle(.plain)
            } else {
                content
            }
        }
        .help(help ?? "")
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if onOpen != nil {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(tint ?? .primary)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.system(size: 12.5))
    }
}
