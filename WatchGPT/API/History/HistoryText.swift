import Foundation

enum HistoryText {
    static let limit = 6000
    static let imageMark = "🖼"

    static func withoutImageLabel(_ text: String) -> String {
        guard text.hasPrefix(imageMark) else { return text }
        let rest = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first ?? ""
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func plain(_ text: String, limit: Int) -> String {
        let cleaned = MathFormat.plain(clean(text))
        guard cleaned.count > limit else { return cleaned }
        return String(cleaned.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func clean(_ text: String, clipped: Bool = true) -> String {
        var s = replace(citations, in: replace(entities, in: text, with: ""), with: "")
        s.unicodeScalars.removeAll { (0xE000...0xF8FF).contains($0.value) }

        // Fences, indentation and separators are part of the message.
        let joined = s.trimmingCharacters(in: .newlines)
        guard !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return clipped ? clip(joined) : joined
    }

    private static let entities = regex("\u{E200}[^\u{E201}]*\u{E201}")
    private static let citations = regex(#"【(?:\d+(?:[:†][^】]*)?|turn\d+[^】]*)】"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func clip(_ text: String) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        let cut = head.suffix(400).lastIndex(of: "\n").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n…"
    }
}
