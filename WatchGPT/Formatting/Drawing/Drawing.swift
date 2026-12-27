import Foundation

struct Drawing: Equatable, Sendable {
    enum Ink: String, CaseIterable, Sendable {
        case blue, orange, green, pink, yellow, purple, red, white, gray

        static let cycle: [Ink] = [.blue, .orange, .green, .pink, .yellow, .purple]
    }

    enum Axes: Sendable {
        case both, horizontal, none
    }

    struct Span: Equatable, Sendable {
        var lower: Double
        var upper: Double

        var length: Double { upper - lower }
        var isFinite: Bool { lower.isFinite && upper.isFinite }

        func contains(_ value: Double) -> Bool { value >= lower && value <= upper }
    }

    enum Curve: Equatable, Sendable {
        case function(DrawExpression, on: Span?)
        case parametric(DrawExpression, DrawExpression, on: Span)
        case polar(DrawExpression, on: Span)

        func point(at value: Double) -> CGPoint {
            switch self {
            case let .function(f, _): return CGPoint(x: value, y: f(value))
            case let .parametric(x, y, _): return CGPoint(x: x(value), y: y(value))
            case let .polar(r, _):
                let radius = r(value)
                return CGPoint(x: radius * cos(value), y: radius * sin(value))
            }
        }
    }

    enum Target: Equatable, Sendable {
        case x, y
        case line(CGPoint, CGPoint)
    }

    enum Element: Equatable, Sendable {
        case curve(Curve)
        case area(DrawExpression, DrawExpression, on: Span)
        case point(CGPoint, hollow: Bool)
        case segment(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case vector(CGPoint, CGPoint)
        case polygon([CGPoint])
        case path([CGPoint], smooth: Bool)
        case circle(CGPoint, Double)
        case angle(CGPoint, CGPoint, CGPoint)
        case drop(CGPoint, onto: [Target])
        case projection(CGPoint, CGPoint, onto: Target)
        case interval(Span, closedLower: Bool, closedUpper: Bool)
        case text(CGPoint)
    }

    struct Item: Equatable, Sendable {
        var element: Element
        var labels: [String] = []
        var ink: Ink
        var dashed = false
        var filled = false

        var label: String? { labels.first }
    }

    var title: String?
    var xLabel: String?
    var yLabel: String?
    var x: Span?
    var y: Span?
    var axes: Axes = .none
    var grid = true
    var equal = true
    var xInPi = false
    var items: [Item] = []

    static let languages: Set<String> = ["draw", "drawing", "plot", "graph"]

    static func isDrawing(_ language: String) -> Bool {
        languages.contains(language.lowercased().split(separator: " ").first.map(String.init) ?? "")
    }

    static func title(in source: String) -> String? {
        for line in source.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "title" else { continue }
            let title = parts[1].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"«»“”")))
            return title.isEmpty ? nil : title
        }
        return nil
    }

    var traces: [Item] {
        items.filter { if case .curve = $0.element { return true }; return false }
    }

    var isNumberLine: Bool { axes == .horizontal }
}
