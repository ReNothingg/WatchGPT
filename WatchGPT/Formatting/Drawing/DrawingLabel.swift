import SwiftUI

enum DrawingLabel {
    static func text(_ label: String, size: CGFloat) -> AttributedString {
        MathFormat.inline(markup(label), size: size)
    }

    static func markup(_ label: String) -> String {
        if label.contains("\\(") || label.contains("$") { return label }
        let plain = label.trimmingCharacters(in: .whitespaces)
        let cyrillic = plain.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) }
        let scripted = plain.contains { "_^\\".contains($0) }
        if cyrillic, !scripted { return plain }
        if !scripted, plain.contains(" "), !plain.contains("=") { return plain }
        if plain.count > 2, plain.allSatisfy(\.isLetter), plain.contains(where: \.isLowercase) { return plain }
        return "\\(\(latex(plain))\\)"
    }

    static func latex(_ label: String) -> String {
        var out = ""
        var rest = label[...]
        while let first = rest.first {
            if first == "_" || first == "^" {
                out.append(first)
                rest = rest.dropFirst()
                guard rest.first != "{", rest.first != "\\" else { continue }
                let index = rest.prefix { $0.isLetter || $0.isNumber || $0 == "′" }
                guard !index.isEmpty else { continue }
                out += "{\(worded(index))}"
                rest = rest.dropFirst(index.count)
            } else if isCyrillic(first) {
                let word = rest.prefix { isCyrillic($0) || $0 == "/" || $0 == " " }
                out += "\\text{\(word)}"
                rest = rest.dropFirst(word.count)
            } else {
                out.append(first)
                rest = rest.dropFirst()
            }
        }
        return out
    }

    private static func worded(_ text: Substring) -> String {
        text.contains(where: isCyrillic) ? "\\text{\(text)}" : String(text)
    }

    private static func isCyrillic(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) }
    }
}

extension Drawing.Ink {
    var color: Color {
        switch self {
        case .blue: return Theme.link
        case .orange: return Color(red: 1, green: 0.62, blue: 0.27)
        case .green: return Color(red: 0.42, green: 0.86, blue: 0.55)
        case .pink: return Color(red: 1, green: 0.5, blue: 0.68)
        case .yellow: return Color(red: 1, green: 0.84, blue: 0.3)
        case .purple: return Color(red: 0.74, green: 0.61, blue: 1)
        case .red: return Color(red: 1, green: 0.4, blue: 0.36)
        case .white: return Theme.accent
        case .gray: return Theme.secondaryText
        }
    }
}

extension Drawing.Item {
    var legend: String? {
        guard case let .curve(curve) = element else { return nil }
        if let label { return DrawingLabel.markup(label) }
        switch curve {
        case let .function(f, _): return "\\(y=\(f.latex)\\)"
        case let .polar(r, _): return "\\(r=\(r.latex)\\)"
        case let .parametric(x, y, _): return "\\(x=\(x.latex)\\), \\(y=\(y.latex)\\)"
        }
    }
}
