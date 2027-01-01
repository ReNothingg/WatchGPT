import SwiftUI

struct MarkdownText: View {
    let text: String
    var style: Font.TextStyle = .body
    var scale: Double = 1
    var live = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedLink: WebLink?

    private struct WebLink: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    var body: some View {
        let base = UIFont.preferredFont(forTextStyle: uiStyle).pointSize
        let size = scale == 1 ? base : (base * scale).rounded()
        MathRichText(text: text, fontSize: size, font: scale == 1 ? .system(style) : .system(size: size), live: live)
            .tint(Theme.link)
            .environment(\.openURL, OpenURLAction { url in
                guard MathFormat.webLink(url) else { return .discarded }
                selectedLink = WebLink(url: url)
                return .handled
            })
            .sheet(item: $selectedLink) { item in
                ScrollView {
                    VStack(spacing: 8) {
                        Text(verbatim: item.url.host ?? "")
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center)
                        if item.url.absoluteString.utf8.count <= 800 {
                            QRCodeView(text: item.url.absoluteString)
                                .frame(width: 124, height: 124)
                                .accessibilityLabel("QR-код ссылки")
                            Text("Наведите камеру iPhone, чтобы открыть.")
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.center)
                        }
                        Link(destination: item.url) {
                            Label("Открыть ссылку", systemImage: "arrow.up.right.square")
                                .font(.footnote)
                        }
                        Text(verbatim: item.url.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.bottom, 8)
                }
            }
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
