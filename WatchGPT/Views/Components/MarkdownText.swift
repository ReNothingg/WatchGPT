import SwiftUI

struct MarkdownText: View {
    let text: String
    var style: Font.TextStyle = .body
    var scale: Double = 1
    var live = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let base = UIFont.preferredFont(forTextStyle: uiStyle).pointSize
        let size = scale == 1 ? base : (base * scale).rounded()
        MathRichText(text: text, fontSize: size, font: scale == 1 ? .system(style) : .system(size: size), live: live)
            .tint(Theme.link)
    }

    private var uiStyle: UIFont.TextStyle {
        switch style {
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        default: return .body
        }
    }
}
