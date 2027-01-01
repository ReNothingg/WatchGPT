import SwiftUI

enum MathFormat {
    enum Block {
        case text(String)
        case heading(Int, String)
        case divider
        case callout(Callout, String)
        case math(String)
        case code(String, String)
        case drawing(String, closed: Bool)
        case table([[String]], [TableAlign])
        case list([ListItem])
        case quote(String)
    }

    enum Callout: String {
        case note, tip, important, warning, caution

        var title: String {
            switch self {
            case .note: return String(localized: "Примечание")
            case .tip: return String(localized: "Совет")
            case .important: return String(localized: "Важно")
            case .warning: return String(localized: "Внимание")
            case .caution: return String(localized: "Осторожно")
            }
        }
    }

    static let maxNesting = 5

    enum TableAlign {
        case leading, center, trailing
    }

    enum ListMarker {
        case bullet
        case number(String)
        case task(Bool)
    }

    struct ListItem {
        let level: Int
        let marker: ListMarker
        var text: String
    }
}
