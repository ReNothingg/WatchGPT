import Foundation

indirect enum DrawExpression: Equatable, Sendable {
    enum Function: String, CaseIterable, Sendable {
        case sin, cos, tan, cot, asin, acos, atan, sinh, cosh, tanh
        case sqrt, cbrt, abs, ln, log, exp, sign, floor, ceil, min, max

        static let aliases: [String: Function] = [
            "tg": .tan, "ctg": .cot, "arcsin": .asin, "arccos": .acos, "arctan": .atan, "arctg": .atan,
            "sh": .sinh, "ch": .cosh, "th": .tanh, "lg": .log, "sgn": .sign,
        ]

        static let names: [String: Function] = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })
            .merging(aliases) { first, _ in first }

        var isPeriodic: Bool { self == .sin || self == .cos || self == .tan || self == .cot }

        var latex: String {
            switch self {
            case .cbrt, .sqrt, .abs, .floor, .ceil: return ""
            case .sign: return "\\operatorname{sign}"
            case .asin: return "\\arcsin"
            case .acos: return "\\arccos"
            case .atan: return "\\arctan"
            case .log: return "\\lg"
            default: return "\\" + rawValue
            }
        }
    }

    case number(Double)
    case constant(String, Double)
    case variable(String)
    case negative(DrawExpression)
    case sum(DrawExpression, DrawExpression)
    case difference(DrawExpression, DrawExpression)
    case product(DrawExpression, DrawExpression)
    case quotient(DrawExpression, DrawExpression)
    case power(DrawExpression, DrawExpression)
    case call(Function, [DrawExpression])

    static let variables: Set<String> = ["x", "t", "phi", "theta"]
    static let constants: [String: Double] = ["pi": .pi, "e": M_E]

    func callAsFunction(_ x: Double) -> Double {
        switch self {
        case let .number(value), let .constant(_, value): return value
        case .variable: return x
        case let .negative(a): return -a(x)
        case let .sum(a, b): return a(x) + b(x)
        case let .difference(a, b): return a(x) - b(x)
        case let .product(a, b): return a(x) * b(x)
        case let .quotient(a, b): return a(x) / b(x)
        case let .power(a, b): return Self.raise(a(x), b(x))
        case let .call(function, arguments): return Self.apply(function, arguments.map { $0(x) })
        }
    }

    private static func raise(_ base: Double, _ exponent: Double) -> Double {
        guard base < 0, exponent != exponent.rounded() else { return pow(base, exponent) }
        for root in [3.0, 5, 7, 9] {
            let scaled = exponent * root
            guard Swift.abs(scaled - scaled.rounded()) < 1e-9 else { continue }
            let size = pow(-base, exponent)
            return scaled.rounded().truncatingRemainder(dividingBy: 2) == 0 ? size : -size
        }
        return .nan
    }

    private static func apply(_ function: Function, _ values: [Double]) -> Double {
        guard let a = values.first else { return .nan }
        switch function {
        case .sin: return Foundation.sin(a)
        case .cos: return Foundation.cos(a)
        case .tan: return Foundation.tan(a)
        case .cot: return 1 / Foundation.tan(a)
        case .asin: return Foundation.asin(a)
        case .acos: return Foundation.acos(a)
        case .atan: return Foundation.atan(a)
        case .sinh: return Foundation.sinh(a)
        case .cosh: return Foundation.cosh(a)
        case .tanh: return Foundation.tanh(a)
        case .sqrt: return a < 0 ? .nan : a.squareRoot()
        case .cbrt: return Foundation.cbrt(a)
        case .abs: return Swift.abs(a)
        case .ln: return a <= 0 ? .nan : Foundation.log(a)
        case .log:
            guard a > 0 else { return .nan }
            return values.count > 1 ? Foundation.log(values[1]) / Foundation.log(a) : log10(a)
        case .exp: return Foundation.exp(a)
        case .sign: return a == 0 ? 0 : a < 0 ? -1 : 1
        case .floor: return a.rounded(.down)
        case .ceil: return a.rounded(.up)
        case .min: return values.min() ?? a
        case .max: return values.max() ?? a
        }
    }

    var isPeriodic: Bool {
        switch self {
        case .number, .constant, .variable: return false
        case let .negative(a): return a.isPeriodic
        case let .sum(a, b), let .difference(a, b), let .product(a, b), let .quotient(a, b), let .power(a, b):
            return a.isPeriodic || b.isPeriodic
        case let .call(function, arguments): return function.isPeriodic || arguments.contains(where: \.isPeriodic)
        }
    }

    var latex: String { latex(above: 0) }

    private var rank: Int {
        switch self {
        case .sum, .difference: return 1
        case .negative: return 1
        case .product: return 2
        case .quotient: return 3
        case .power: return 4
        default: return 5
        }
    }

    private func latex(above parent: Int) -> String {
        let body: String
        switch self {
        case let .number(value): body = DrawNumber.latex(value)
        case let .constant(name, _): body = Self.name(name)
        case let .variable(name): body = Self.name(name)
        case let .negative(a): body = "-" + a.latex(above: 2)
        case let .sum(a, b): body = a.latex(above: 1) + "+" + b.latex(above: 1)
        case let .difference(a, b): body = a.latex(above: 1) + "-" + b.latex(above: 2)
        case let .product(a, b):
            let right = b.latex(above: 2)
            body = a.latex(above: 2) + (right.first?.isNumber == true ? "\\cdot " : " ") + right
        case let .quotient(a, b): body = "\\frac{\(a.latex)}{\(b.latex)}"
        case let .power(a, b):
            if case let .call(function, arguments) = a, !function.latex.isEmpty {
                body = "\(function.latex)^{\(b.latex)}" + Self.argument(arguments)
            } else {
                body = "{\(a.latex(above: 5))}^{\(b.latex)}"
            }
        case let .call(function, arguments):
            let first = arguments.first?.latex ?? ""
            switch function {
            case .sqrt: body = "\\sqrt{\(first)}"
            case .cbrt: body = "\\sqrt[3]{\(first)}"
            case .abs: body = "|\(first)|"
            case .floor: body = "\\lfloor \(first)\\rfloor "
            case .ceil: body = "\\lceil \(first)\\rceil "
            case .exp: body = "e^{\(first)}"
            case .log where arguments.count > 1: body = "\\log_{\(first)}" + Self.argument(Array(arguments.dropFirst()))
            default: body = function.latex + Self.argument(arguments)
            }
        }
        return rank < parent ? "(\(body))" : body
    }

    private static func argument(_ arguments: [DrawExpression]) -> String {
        if arguments.count == 1, arguments[0].rank == 5 {
            if case .call = arguments[0] {} else { return " " + arguments[0].latex }
        }
        return "(" + arguments.map(\.latex).joined(separator: "; ") + ")"
    }

    static func name(_ name: String) -> String {
        if ["pi", "phi", "theta"].contains(name) { return "\\\(name) " }
        guard name.count > 1, let first = name.first else { return name }
        let index = name.dropFirst().drop { $0 == "_" }
        return "\(first)_{\(index)}"
    }
}

enum DrawNumber {
    static func text(_ value: Double, digits: Int = 2) -> String {
        guard value.isFinite else { return value < 0 ? "−∞" : value > 0 ? "∞" : "—" }
        let scale = pow(10, Double(digits))
        var rounded = (value * scale).rounded() / scale
        if rounded == 0 { rounded = 0 }
        if Swift.abs(rounded) >= 100_000 {
            let exponent = Int(log10(Swift.abs(rounded)).rounded(.down))
            let mantissa = text(rounded / pow(10, Double(exponent)), digits: 1)
            return mantissa + "·10" + exponent.formatted().map { superscripts[$0] ?? String($0) }.joined()
        }
        return rounded.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never))
            .replacingOccurrences(of: "-", with: "−")
    }

    private static let superscripts: [Character: String] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
    ]

    static func latex(_ value: Double) -> String {
        text(value, digits: 4).replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: "{,}")
    }

    static func pi(_ value: Double) -> String {
        let ratio = value / .pi
        for denominator in [1.0, 2, 3, 4, 6, 12] {
            let numerator = (ratio * denominator).rounded()
            guard Swift.abs(ratio * denominator - numerator) < 1e-6 else { continue }
            if numerator == 0 { return "0" }
            let sign = numerator < 0 ? "−" : ""
            let size = Swift.abs(numerator)
            let head = sign + (size == 1 ? "" : String(Int(size))) + "π"
            return denominator == 1 ? head : head + "/" + String(Int(denominator))
        }
        return text(value)
    }
}

struct DrawExpressionParser {
    private let characters: [Character]
    private let constants: [String: Double]
    private var index = 0
    private var bars = 0
    private var depth = 0

    static func parse(_ source: String, constants: [String: Double] = [:]) -> DrawExpression? {
        var parser = DrawExpressionParser(source, constants: constants)
        guard let result = parser.sum(), parser.peek == nil else { return nil }
        return result
    }

    static func value(_ source: String, constants: [String: Double] = [:]) -> Double? {
        guard let expression = parse(source, constants: constants), !expression.hasVariable else { return nil }
        let value = expression(0)
        return value.isNaN ? nil : value
    }

    private init(_ source: String, constants: [String: Double]) {
        characters = Array(Self.normalized(source))
        self.constants = constants
    }

    private static let replacements: [(String, String)] = [
        ("\\cdot", "*"), ("\\times", "*"), ("\\left", ""), ("\\right", ""), ("\\,", ""), ("\\", ""),
        ("{", "("), ("}", ")"), ("**", "^"), ("−", "-"), ("–", "-"), ("·", "*"), ("×", "*"), ("⋅", "*"), ("÷", "/"),
        ("²", "^2"), ("³", "^3"), ("⁴", "^4"), ("√", " sqrt "), ("π", " pi "), ("φ", " phi "), ("θ", " theta "),
        ("∞", " inf "), ("х", "x"), ("е", "e"), ("°", "*pi/180"),
    ]

    private static func normalized(_ source: String) -> String {
        replacements.reduce(source) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private var peek: Character? {
        mutating get {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
            return index < characters.count ? characters[index] : nil
        }
    }

    private mutating func take(_ character: Character) -> Bool {
        guard peek == character else { return false }
        index += 1
        return true
    }

    private mutating func sum() -> DrawExpression? {
        depth += 1
        defer { depth -= 1 }
        guard depth < 40, var left = product() else { return nil }
        while true {
            if take("+") {
                guard let right = product() else { return nil }
                left = .sum(left, right)
            } else if take("-") {
                guard let right = product() else { return nil }
                left = .difference(left, right)
            } else {
                return left
            }
        }
    }

    private mutating func product() -> DrawExpression? {
        guard var left = signed() else { return nil }
        while let next = peek {
            if take("*") {
                guard let right = signed() else { return nil }
                left = .product(left, right)
            } else if take("/") {
                guard let right = signed() else { return nil }
                left = .quotient(left, right)
            } else if startsFactor(next) {
                guard let right = power() else { return nil }
                left = .product(left, right)
            } else {
                break
            }
        }
        return left
    }

    private func startsFactor(_ character: Character) -> Bool {
        character.isNumber || character.isLetter || character == "(" || (character == "|" && bars == 0)
    }

    private mutating func signed() -> DrawExpression? {
        depth += 1
        defer { depth -= 1 }
        guard depth < 40 else { return nil }
        if take("-") { return signed().map { .negative($0) } }
        if take("+") { return signed() }
        return power()
    }

    private mutating func power() -> DrawExpression? {
        guard let base = primary() else { return nil }
        guard take("^") else { return base }
        return signed().map { .power(base, $0) }
    }

    private mutating func primary() -> DrawExpression? {
        guard let next = peek else { return nil }
        if next.isNumber || next == "." { return number() }
        if take("(") {
            let outer = bars
            bars = 0
            defer { bars = outer }
            guard let inner = sum(), take(")") else { return nil }
            return inner
        }
        if take("|") {
            bars += 1
            guard let inner = sum(), take("|") else { return nil }
            bars -= 1
            return .call(.abs, [inner])
        }
        return next.isLetter ? identifier() : nil
    }

    private mutating func number() -> DrawExpression? {
        var text = ""
        while index < characters.count, characters[index].isNumber || characters[index] == "." {
            if characters[index] == ".", index + 1 < characters.count, characters[index + 1] == "." { break }
            text.append(characters[index])
            index += 1
        }
        return Double(text).map { .number($0) }
    }

    private mutating func identifier() -> DrawExpression? {
        var end = index
        while end < characters.count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" { end += 1 }
        for stop in stride(from: end, to: index, by: -1) {
            let name = String(characters[index..<stop])
            let lowered = name.lowercased()
            if let value = constants[name] {
                index = stop
                return .constant(name, value)
            }
            if lowered == "inf" || lowered == "infinity" {
                index = stop
                return .number(.infinity)
            }
            if lowered == "frac" {
                index = stop
                guard let top = primary(), let bottom = primary() else { return nil }
                return .quotient(top, bottom)
            }
            if let base = ["log2": 2.0, "log_2": 2, "log10": 10, "log_10": 10][lowered] {
                index = stop
                guard let arguments = arguments(), let first = arguments.first else { return nil }
                return .call(.log, base == 10 ? [first] : [.number(base), first])
            }
            if let function = DrawExpression.Function.names[lowered] {
                index = stop
                return call(function)
            }
            if DrawExpression.variables.contains(lowered) {
                index = stop
                return .variable(lowered)
            }
            if let value = DrawExpression.constants[lowered] {
                index = stop
                return .constant(lowered, value)
            }
        }
        return nil
    }

    private mutating func call(_ function: DrawExpression.Function) -> DrawExpression? {
        var exponent: DrawExpression?
        if take("^") {
            guard let raised = signed() else { return nil }
            exponent = raised
        }
        guard let arguments = arguments() else { return nil }
        let call = DrawExpression.call(function, arguments)
        return exponent.map { .power(call, $0) } ?? call
    }

    private mutating func arguments() -> [DrawExpression]? {
        if take("(") {
            let outer = bars
            bars = 0
            defer { bars = outer }
            var list: [DrawExpression] = []
            repeat {
                guard let next = sum() else { return nil }
                list.append(next)
            } while take(",") || take(";")
            return take(")") ? list : nil
        }
        guard var argument = power() else { return nil }
        while let next = peek, next.isNumber || next.isLetter {
            guard !startsFunction() else { break }
            guard let factor = power() else { return nil }
            argument = .product(argument, factor)
        }
        return [argument]
    }

    private func startsFunction() -> Bool {
        var end = index
        while end < characters.count, characters[end].isLetter { end += 1 }
        return stride(from: end, to: index, by: -1).contains {
            DrawExpression.Function.names[String(characters[index..<$0]).lowercased()] != nil
        }
    }
}

extension DrawExpression {
    var hasVariable: Bool {
        switch self {
        case .number, .constant: return false
        case .variable: return true
        case let .negative(a): return a.hasVariable
        case let .sum(a, b), let .difference(a, b), let .product(a, b), let .quotient(a, b), let .power(a, b):
            return a.hasVariable || b.hasVariable
        case let .call(_, arguments): return arguments.contains(where: \.hasVariable)
        }
    }
}
