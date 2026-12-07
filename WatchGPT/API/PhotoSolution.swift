import Foundation

struct PhotoSolution: Identifiable {
    let id: UUID
    let pages: [String]
    let hasSteps: Bool

    init?(message: ChatMessage) {
        guard message.role == .assistant, message.photoSolution == true, !message.isError else { return nil }
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var sections: [String] = []
        var draft: [String] = []
        var insideCode = false
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("```") { insideCode.toggle() }
            if trimmed == "---", !insideCode {
                Self.append(draft, to: &sections)
                draft.removeAll(keepingCapacity: true)
            } else {
                draft.append(line)
            }
        }
        Self.append(draft, to: &sections)
        id = message.id
        hasSteps = sections.count > 1
        pages = hasSteps ? sections : [text]
    }

    private static func append(_ lines: [String], to sections: inout [String]) {
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { sections.append(text) }
    }
}
