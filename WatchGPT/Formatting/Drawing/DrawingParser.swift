import Foundation

struct DrawingParser {
    private var drawing = Drawing()
    private var points: [String: CGPoint] = [:]
    private var constants: [String: Double] = [:]
    private var hue = 0
    private var axesSet = false
    private var equalSet = false

    static let itemLimit = 60

    static func parse(_ source: String) -> Drawing? {
        var parser = DrawingParser()
        for line in source.components(separatedBy: .newlines) where parser.drawing.items.count < itemLimit {
            parser.read(line.trimmingCharacters(in: .whitespaces))
        }
        return parser.finished()
    }

    private mutating func finished() -> Drawing? {
        guard !drawing.items.isEmpty else { return nil }
        var hasFunction = false
        var needsAxes = false
        var needsEqual = false
        var onlyLine = true
        let isFigure = drawing.items.contains {
            switch $0.element {
            case .polygon, .circle, .segment, .line: return true
            default: return false
            }
        }
        for item in drawing.items {
            switch item.element {
            case .curve(.function), .area:
                hasFunction = true
                onlyLine = false
            case .curve:
                needsAxes = true
                onlyLine = false
            case .vector, .path:
                if !isFigure { needsAxes = true }
                onlyLine = false
            case let .drop(_, targets):
                if targets.contains(where: { $0 == .x || $0 == .y }) { needsAxes = true }
                onlyLine = false
            case let .projection(_, _, target):
                if case .line = target { needsEqual = true } else { needsAxes = true }
                onlyLine = false
            case .circle, .angle:
                needsEqual = true
                onlyLine = false
            case .interval: break
            case let .point(point, _):
                if point.y != 0 { onlyLine = false }
            default: onlyLine = false
            }
        }
        let hasInterval = drawing.items.contains { if case .interval = $0.element { return true }; return false }
        if !axesSet {
            drawing.axes = hasInterval && onlyLine ? .horizontal : hasFunction || needsAxes ? .both : .none
        }
        if !equalSet { drawing.equal = !hasFunction || needsEqual }
        if drawing.x == nil, drawing.traces.contains(where: {
            if case let .curve(.function(f, _)) = $0.element { return f.isPeriodic }
            return false
        }) {
            drawing.xInPi = true
        }
        return drawing
    }

    private mutating func read(_ line: String) {
        guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("//") else { return }
        if let colon = line.firstIndex(of: ":"),
           setting(line[..<colon].trimmingCharacters(in: .whitespaces).lowercased(),
                   String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)) {
            return
        }
        var line = Line(line)
        let rest = line.text
        let word = String(rest.prefix { $0.isLetter }).lowercased()
        let tail = String(rest.dropFirst(word.count)).trimmingCharacters(in: CharacterSet(charactersIn: ": \t"))
        if ["axes", "grid", "equal"].contains(word), setting(word, tail.isEmpty ? "on" : tail) { return }
        guard Self.commands.contains(word), !tail.hasPrefix("=") else {
            if rest.contains("=") { plot(rest, &line) }
            return
        }
        line.text = tail
        command(word, &line)
    }

    private static let commands: Set<String> = [
        "let", "plot", "func", "function", "param", "parametric", "polar", "area", "fill", "point", "dot", "hollow",
        "segment", "line", "vector", "arrow", "ray", "polygon", "triangle", "rect", "polyline", "curve", "path", "circle",
        "angle", "project", "projection", "interval", "text", "label",
    ]

    private mutating func setting(_ key: String, _ value: String) -> Bool {
        let plain = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“” "))
        let on = !["off", "no", "false", "none"].contains(plain.lowercased())
        switch key {
        case "title": drawing.title = plain.isEmpty ? nil : plain
        case "x", "t":
            guard let span = span(plain), span.isFinite else { return false }
            drawing.x = span
            drawing.xInPi = plain.contains("pi") || plain.contains("π")
        case "y":
            guard let span = span(plain), span.isFinite else { return false }
            drawing.y = span
        case "xlabel": drawing.xLabel = plain
        case "ylabel": drawing.yLabel = plain
        case "axes":
            axesSet = true
            drawing.axes = plain.lowercased() == "x" ? .horizontal : on ? .both : .none
        case "grid": drawing.grid = on
        case "equal":
            equalSet = true
            drawing.equal = on
        default: return false
        }
        return true
    }

    private struct Line {
        var text: String
        var labels: [String] = []
        var ink: Drawing.Ink?
        var dashed = false
        var filled = false
        var hollow = false

        private static let inks: [String: Drawing.Ink] = {
            var names = Dictionary(uniqueKeysWithValues: Drawing.Ink.allCases.map { ($0.rawValue, $0) })
            names["grey"] = .gray
            names["cyan"] = .blue
            names["violet"] = .purple
            names["black"] = .white
            names["magenta"] = .pink
            return names
        }()

        init(_ source: String) {
            var plain = ""
            var quoted: String?
            for character in source {
                if "\"«»“”".contains(character) {
                    if let done = quoted {
                        labels.append(done)
                        quoted = nil
                        plain.append(" ")
                    } else {
                        quoted = ""
                    }
                } else if quoted != nil {
                    quoted?.append(character)
                } else {
                    plain.append(character)
                }
            }
            if let quoted, !quoted.isEmpty { labels.append(quoted) }
            text = plain.trimmingCharacters(in: .whitespaces)
            while let space = text.lastIndex(where: \.isWhitespace) {
                let word = text[text.index(after: space)...].lowercased()
                if let ink = Self.inks[word] {
                    self.ink = ink
                } else if ["dashed", "dotted", "dash"].contains(word) {
                    dashed = true
                } else if ["filled", "fill", "shaded"].contains(word) {
                    filled = true
                } else if ["hollow", "open"].contains(word) {
                    hollow = true
                } else if !["solid", "bold", "thick", "thin"].contains(word) {
                    break
                }
                text = text[..<space].trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private mutating func add(_ element: Drawing.Element, _ line: Line, ink: Drawing.Ink? = nil, labels: [String]? = nil) {
        drawing.items.append(Drawing.Item(
            element: element,
            labels: labels ?? line.labels,
            ink: line.ink ?? ink ?? .white,
            dashed: line.dashed,
            filled: line.filled
        ))
    }

    private mutating func nextInk() -> Drawing.Ink {
        defer { hue += 1 }
        return Drawing.Ink.cycle[hue % Drawing.Ink.cycle.count]
    }

    private var recentInk: Drawing.Ink { Drawing.Ink.cycle[max(0, hue - 1) % Drawing.Ink.cycle.count] }

    private mutating func command(_ word: String, _ line: inout Line) {
        switch word {
        case "let": define(line.text)
        case "plot", "func", "function": plot(line.text, &line)
        case "param", "parametric": parametric(line)
        case "polar":
            let (body, range) = ranged(line.text)
            guard let r = expression(rightSide(body)) else { return }
            add(.curve(.polar(r, on: range ?? .init(lower: 0, upper: 2 * .pi))), line, ink: line.ink ?? nextInk())
        case "area", "fill": area(line)
        case "interval": interval(line)
        case "circle":
            var rest = line.text[...]
            guard let center = point(&rest) else { return }
            let size = rest.trimmingCharacters(in: CharacterSet(charactersIn: ", \t"))
            let radius: Double?
            var edge = size[...]
            if let through = point(&edge) {
                radius = hypot(through.x - center.x, through.y - center.y)
            } else {
                var text = size
                for prefix in ["radius", "r"] where text.lowercased().hasPrefix(prefix) {
                    text = String(text.dropFirst(prefix.count))
                    break
                }
                radius = value(text.trimmingCharacters(in: CharacterSet(charactersIn: "=: ")))
            }
            guard let radius, radius > 0, radius.isFinite else { return }
            add(.circle(center, radius), line)
        case "point", "dot", "hollow": point(line, hollow: line.hollow || word == "hollow")
        case "text", "label":
            guard let at = list(line.text).first, !line.labels.isEmpty else { return }
            add(.text(at), line)
        case "project", "projection": project(line)
        default: shape(word, line)
        }
    }

    private mutating func shape(_ word: String, _ line: Line) {
        let list = list(line.text)
        guard list.count >= 2 else { return }
        switch word {
        case "segment": add(.segment(list[0], list[1]), line)
        case "line": add(.line(list[0], list[1]), line)
        case "vector", "arrow", "ray":
            let ink = line.ink ?? nextInk()
            add(.vector(list[0], list[1]), line, ink: ink)
        case "polygon", "triangle":
            if list.count > 2 { add(.polygon(list), line) }
        case "rect":
            let (a, b) = (list[0], list[1])
            add(.polygon([a, CGPoint(x: b.x, y: a.y), b, CGPoint(x: a.x, y: b.y)]), line)
        case "angle":
            if list.count > 2 { add(.angle(list[0], list[1], list[2]), line, ink: .yellow) }
        default:
            let ink = line.ink ?? nextInk()
            add(.path(list, smooth: word == "curve"), line, ink: ink)
        }
    }

    private mutating func define(_ text: String) {
        let sides = text.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard sides.count == 2 else { return }
        var rest = sides[1][...]
        if sides[1].hasPrefix("("), let point = point(&rest), rest.trimmingCharacters(in: .whitespaces).isEmpty {
            points[sides[0]] = point
        } else if let value = value(sides[1]), !DrawExpression.variables.contains(sides[0]) {
            constants[sides[0]] = value
        }
    }

    private mutating func plot(_ text: String, _ line: inout Line) {
        let (body, range) = ranged(text)
        let sides = body.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if sides.count == 2, sides[0].lowercased() == "x", let x = value(sides[1]) {
            add(.line(CGPoint(x: x, y: 0), CGPoint(x: x, y: 1)), line, ink: .gray)
            return
        }
        if sides.count == 2, !Self.isFunctionName(sides[0]) { return }
        guard let f = expression(sides.last ?? "") else { return }
        add(.curve(.function(f, on: range)), line, ink: line.ink ?? nextInk())
    }

    private static func isFunctionName(_ text: String) -> Bool {
        guard let first = text.first, first.isLetter else { return false }
        let name = text.prefix { $0 != "(" }
        return name.count <= 4 && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" || $0 == "′" }
    }

    private mutating func parametric(_ line: Line) {
        let (body, range) = ranged(line.text)
        var inner = body
        if inner.hasPrefix("("), inner.hasSuffix(")"), Self.split(inner).count < 2 { inner = String(inner.dropFirst().dropLast()) }
        let parts = Self.split(inner)
        guard parts.count == 2, let x = expression(rightSide(parts[0])), let y = expression(rightSide(parts[1])) else { return }
        add(.curve(.parametric(x, y, on: range ?? .init(lower: 0, upper: 2 * .pi))), line, ink: line.ink ?? nextInk())
    }

    private mutating func area(_ line: Line) {
        let (body, range) = ranged(line.text)
        var parts = body.components(separatedBy: " to ")
        if parts.count == 1 { parts = body.components(separatedBy: " and ") }
        if parts.count == 1 { parts = Self.split(body) }
        guard let upper = expression(rightSide(parts[0])),
              let span = range ?? drawing.x, span.isFinite else { return }
        let lower = parts.count > 1 ? expression(rightSide(parts[1])) : .number(0)
        guard let lower else { return }
        add(.area(lower, upper, on: span), line, ink: line.ink ?? recentInk)
    }

    private mutating func interval(_ line: Line) {
        let text = line.text
        guard let first = text.first, let last = text.last, "([".contains(first), ")]".contains(last) else { return }
        let parts = Self.split(String(text.dropFirst().dropLast()))
        guard parts.count == 2, let lower = value(parts[0]), let upper = value(parts[1]), lower <= upper else { return }
        add(.interval(.init(lower: lower, upper: upper), closedLower: first == "[" && lower.isFinite,
                      closedUpper: last == "]" && upper.isFinite), line, ink: .blue)
    }

    private mutating func point(_ line: Line, hollow: Bool) {
        var line = line
        var rest = line.text[...]
        let name = rest.prefix { $0 != "(" }.trimmingCharacters(in: CharacterSet(charactersIn: "= \t"))
        if rest.contains("("), !name.isEmpty { rest = rest.drop { $0 != "(" } }
        guard let at = point(&rest) else { return }
        if !name.isEmpty, line.labels.isEmpty { line.labels = [name] }
        for key in [name, line.labels.first ?? ""] where !key.isEmpty { points[key] = at }
        add(.point(at, hollow: hollow), line)
    }

    private mutating func project(_ line: Line) {
        var text = line.text
        var axis: [CGPoint] = []
        if let onto = text.range(of: " onto ") {
            let target = String(text[onto.upperBound...])
            text = String(text[..<onto.lowerBound])
            axis = list(target)
            if axis.count < 2 { text += " " + target }
        }
        let source = list(text)
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        let onX = words.contains("x") || words.contains("ox")
        let onY = words.contains("y") || words.contains("oy")
        guard let start = source.first else { return }
        var targets: [Drawing.Target] = []
        if axis.count >= 2 {
            targets = [.line(axis[0], axis[1])]
        } else {
            if onX || !onY { targets.append(.x) }
            if onY || !onX { targets.append(.y) }
        }
        guard source.count > 1 else {
            add(.drop(start, onto: targets), line, ink: .orange)
            return
        }
        for (index, target) in targets.enumerated() {
            let labels = line.labels.indices.contains(index) ? [line.labels[index]] : []
            add(.projection(start, source[1], onto: target), line, ink: index == 0 ? .orange : .green, labels: labels)
        }
    }

    private func expression(_ text: String) -> DrawExpression? {
        DrawExpressionParser.parse(text, constants: constants)
    }

    private func value(_ text: String) -> Double? {
        DrawExpressionParser.value(text, constants: constants)
    }

    private func rightSide(_ text: String) -> String {
        guard let equals = text.lastIndex(of: "=") else { return text }
        return String(text[text.index(after: equals)...])
    }

    private func ranged(_ text: String) -> (body: String, span: Drawing.Span?) {
        for marker in [" on ", " for ", " where ", ", "] {
            guard let found = text.range(of: marker, options: .backwards),
                  let span = span(String(text[found.upperBound...])) else { continue }
            return (text[..<found.lowerBound].trimmingCharacters(in: .whitespaces), span)
        }
        return (text, nil)
    }

    private func span(_ text: String) -> Drawing.Span? {
        var body = text.trimmingCharacters(in: .whitespaces)
        for relation in ["<=", "≤", "<"] where body.contains(relation) {
            let parts = body.components(separatedBy: relation)
            guard parts.count == 3 else { return nil }
            return span(parts[0], parts[2])
        }
        for prefix in ["x in", "t in", "x ∈", "t ∈", "x =", "t =", "x=", "t="] where body.hasPrefix(prefix) {
            body = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        for separator in ["...", "..", "…", " to "] {
            let parts = body.components(separatedBy: separator)
            if parts.count == 2 { return span(parts[0], parts[1]) }
        }
        if let first = body.first, let last = body.last, "([".contains(first), ")]".contains(last) {
            let parts = Self.split(String(body.dropFirst().dropLast()))
            if parts.count == 2 { return span(parts[0], parts[1]) }
        }
        return nil
    }

    private func span(_ lower: String, _ upper: String) -> Drawing.Span? {
        guard let lower = value(lower), let upper = value(upper), lower < upper else { return nil }
        return Drawing.Span(lower: lower, upper: upper)
    }

    private func list(_ text: String) -> [CGPoint] {
        var rest = text[...]
        var found: [CGPoint] = []
        while !rest.isEmpty, found.count < 200 {
            if let next = point(&rest) {
                found.append(next)
            } else if rest.first?.isLetter == true {
                rest = rest.drop { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" }
            } else {
                rest = rest.dropFirst()
            }
        }
        return found
    }

    private func point(_ rest: inout Substring) -> CGPoint? {
        let trimmed = rest.drop { $0.isWhitespace || $0 == "," }
        guard let first = trimmed.first else { return nil }
        if first == "(" {
            var depth = 0
            guard let close = trimmed.indices.first(where: {
                if trimmed[$0] == "(" { depth += 1 }
                if trimmed[$0] == ")" { depth -= 1 }
                return depth == 0
            }) else { return nil }
            let parts = Self.split(String(trimmed[trimmed.index(after: trimmed.startIndex)..<close]))
            guard parts.count == 2, let x = value(parts[0]), let y = value(parts[1]), x.isFinite, y.isFinite else { return nil }
            rest = trimmed[trimmed.index(after: close)...]
            return CGPoint(x: x, y: y)
        }
        let name = trimmed.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" }
        if let known = points[String(name)] {
            rest = trimmed.dropFirst(name.count)
            return known
        }
        let letters = name.map(String.init)
        guard letters.count > 1, letters.count <= 6, letters.allSatisfy({ points[$0] != nil }) else { return nil }
        rest = trimmed.dropFirst()
        return points[letters[0]]
    }

    private static func split(_ text: String) -> [String] {
        let separator: Character = text.contains(";") ? ";" : ","
        var parts = [""]
        var depth = 0
        for character in text {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if character == separator, depth == 0 {
                parts.append("")
            } else {
                parts[parts.count - 1].append(character)
            }
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
