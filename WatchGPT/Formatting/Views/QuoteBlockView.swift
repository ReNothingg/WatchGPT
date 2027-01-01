import SwiftUI

struct QuoteBlockView: View {
    let text: String
    let fontSize: CGFloat
    let font: Font
    var live = false
    var depth: Int
    var kind: MathFormat.Callout?

    private var accent: Color {
        switch kind {
        case .note: return Theme.link
        case .tip: return .mint
        case .important: return .purple
        case .warning: return .orange
        case .caution: return Theme.danger
        case nil: return Theme.secondaryText
        }
    }

    private var symbol: String {
        switch kind {
        case .note: return "info.circle"
        case .tip: return "lightbulb"
        case .important: return "exclamationmark.bubble"
        case .warning: return "exclamationmark.triangle"
        case .caution: return "exclamationmark.octagon"
        case nil: return "quote.opening"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: (fontSize * 0.45).rounded()) {
            if kind == nil {
                Capsule().fill(Theme.secondaryText.opacity(0.65)).frame(width: 2.5)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let kind {
                    Label(kind.title, systemImage: symbol)
                        .font(.system(size: max(11, (fontSize * 0.84).rounded()), weight: .semibold))
                        .foregroundStyle(accent)
                }
                if !text.isEmpty {
                    MathRichText(text: text, fontSize: fontSize, font: font, live: live, depth: depth)
                        .foregroundStyle(kind == nil ? Theme.accent.opacity(0.82) : Theme.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(kind == nil ? 0 : 9)
        .background(accent.opacity(kind == nil ? 0 : 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
