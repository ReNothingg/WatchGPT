import SwiftUI

enum AnswerDrawingSize: String, CaseIterable {
    case compact, regular

    static let key = "answer.drawingSize"

    var inset: CGFloat { self == .compact ? 22 : 7 }
    var title: String {
        switch self {
        case .compact: return String(localized: "Маленький")
        case .regular: return String(localized: "Обычный")
        }
    }
}

struct DrawingBlockView: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @AppStorage(AnswerDrawingSize.key) private var size = AnswerDrawingSize.compact
    let source: String
    let closed: Bool
    let fontSize: CGFloat
    let live: Bool
    @State private var shown = false
    @State private var previewed = false
    @State private var progress = 1.0

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.closed == rhs.closed && lhs.fontSize == rhs.fontSize && lhs.live == rhs.live
    }

    var body: some View {
        if live && !closed {
            // Only render complete commands. A partial coordinate can change the entire viewport.
            let prefix = source.lastIndex(of: "\n").map { String(source[..<$0]) } ?? ""
            VStack(alignment: .leading, spacing: 3) {
                Label("Рисую…", systemImage: "pencil.tip")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.link)
                    .symbolEffect(.pulse, isActive: !reduceMotion && !isLuminanceReduced)
                if !prefix.isEmpty, let sketch = DrawingCache.drawing(prefix) {
                    canvas(sketch, progress: 1)
                        .accessibilityHidden(true)
                        .onAppear { previewed = true }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        } else if let drawing = DrawingCache.drawing(source) {
            card(drawing)
        } else {
            CodeBlockView(language: "draw", code: source, fontSize: fontSize)
        }
    }

    private func canvas(_ drawing: Drawing, progress: Double) -> some View {
        GeometryReader { geometry in
            DrawingCanvas(drawing: drawing, space: .fit(drawing, in: geometry.size), progress: progress)
        }
        .aspectRatio(1 / DrawingSpace.aspect(of: drawing), contentMode: .fit)
        .clipped()
        .padding(.horizontal, size.inset)
    }

    private func card(_ drawing: Drawing) -> some View {
        Button {
            shown = true
        } label: {
            VStack(alignment: .leading, spacing: size == .compact ? 3 : 5) {
                if let title = drawing.title {
                    Text(MathFormat.inline(title, size: (fontSize * 0.8).rounded()))
                        .font(.system(size: (fontSize * 0.8).rounded(), weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 3)
                }
                canvas(drawing, progress: progress)
                DrawingLegend(items: drawing.traces, fontSize: (fontSize * 0.78).rounded())
            }
            .padding(.vertical, size == .compact ? 1 : 7)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .fullScreenCover(isPresented: $shown) {
            DrawingViewer(drawing: drawing)
        }
        .onAppear {
            guard live, !previewed, !reduceMotion, !isLuminanceReduced else { return }
            previewed = true
            progress = 0
            withAnimation(.easeInOut(duration: 0.9)) { progress = 1 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DrawingSummary.text(drawing))
        .accessibilityHint("Открыть чертёж на весь экран")
        .accessibilityAddTraits(.isButton)
    }
}

private enum DrawingCache {
    private final class Box {
        let value: Drawing?
        init(_ value: Drawing?) { self.value = value }
    }

    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 30
        return cache
    }()

    static func drawing(_ source: String) -> Drawing? {
        let key = source as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = DrawingParser.parse(source)
        cache.setObject(Box(value), forKey: key)
        return value
    }
}

enum DrawingSummary {
    static func text(_ drawing: Drawing) -> String {
        let title = drawing.title ?? String(localized: "Чертёж")
        let formulas = drawing.traces.compactMap(\.legend).map { MathFormat.plain($0) }
        let points = drawing.items.compactMap { item -> String? in
            guard case let .point(point, _) = item.element, let label = item.label else { return nil }
            return "\(MathFormat.plain(DrawingLabel.markup(label))) (\(DrawNumber.text(point.x)); \(DrawNumber.text(point.y)))"
        }
        return ([title] + formulas + points).joined(separator: ", ")
    }
}

private struct DrawingLegend: View {
    let items: [Drawing.Item]
    let fontSize: CGFloat

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.prefix(4).enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Capsule()
                            .fill(item.ink.color)
                            .frame(width: 10, height: 3)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + fontSize * 0.25 }
                        Text(MathFormat.inline(item.legend ?? "", size: fontSize))
                            .font(.system(size: fontSize))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 1)
        }
    }
}
