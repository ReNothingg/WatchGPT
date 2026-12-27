import CoreGraphics
import Foundation

struct DrawingSpace: Equatable {
    var x: Drawing.Span
    var y: Drawing.Span
    var size: CGSize

    var unit: CGSize { CGSize(width: size.width / x.length, height: size.height / y.length) }

    func pixel(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - x.lower) / x.length * size.width,
                y: (y.upper - point.y) / y.length * size.height)
    }

    func world(_ pixel: CGPoint) -> CGPoint {
        CGPoint(x: x.lower + pixel.x / size.width * x.length,
                y: y.upper - pixel.y / size.height * y.length)
    }

    func clamped(_ point: CGPoint) -> CGPoint {
        let p = pixel(point)
        return CGPoint(x: min(size.width * 5, max(-size.width * 4, p.x)), y: min(size.height * 5, max(-size.height * 4, p.y)))
    }

    func moved(center: CGSize, zoom: Double) -> DrawingSpace {
        func span(_ base: Drawing.Span, _ shift: Double) -> Drawing.Span {
            let middle = (base.lower + base.upper) / 2 + shift * base.length
            let half = base.length / 2 / zoom
            return .init(lower: middle - half, upper: middle + half)
        }
        return DrawingSpace(x: span(x, center.width), y: span(y, center.height), size: size)
    }

    static func aspect(of drawing: Drawing) -> Double {
        guard !drawing.isNumberLine else { return 0.42 }
        guard drawing.equal else { return 0.78 }
        let bounds = DrawingBounds(drawing)
        return min(1.05, max(0.5, bounds.y.length / bounds.x.length))
    }

    static func fit(_ drawing: Drawing, in size: CGSize, insets: (top: Double, bottom: Double) = (0, 0)) -> DrawingSpace {
        let bounds = DrawingBounds(drawing)
        var x = bounds.x
        var y = bounds.y
        let height = max(1, size.height - insets.top - insets.bottom)
        if drawing.equal, !drawing.isNumberLine {
            let ratio = height / max(1, size.width)
            if y.length / x.length > ratio {
                x = x.widened(to: y.length / ratio)
            } else {
                y = y.widened(to: x.length * ratio)
            }
        }
        if drawing.axes == .both {
            x = x.withRoom(before: 0, pixels: 18, of: size.width)
            y = y.withRoom(before: 0, pixels: 23, of: height)
        }
        let unit = y.length / height
        y = .init(lower: y.lower - insets.bottom * unit, upper: y.upper + insets.top * unit)
        return DrawingSpace(x: x, y: y, size: size)
    }
}

extension Drawing.Span {
    func widened(to length: Double) -> Drawing.Span {
        let middle = (lower + upper) / 2
        return .init(lower: middle - length / 2, upper: middle + length / 2)
    }

    func withRoom(before value: Double, pixels: Double, of size: Double) -> Drawing.Span {
        guard lower <= value, value < upper, size > pixels * 2 else { return self }
        guard (value - lower) / length * size < pixels else { return self }
        return .init(lower: value - (upper - value) * pixels / (size - pixels), upper: upper)
    }

    func padded(_ fraction: Double) -> Drawing.Span {
        widened(to: length * (1 + 2 * fraction))
    }
}

struct DrawingBounds {
    let x: Drawing.Span
    let y: Drawing.Span

    private struct Extent {
        var low = Double.infinity
        var high = -Double.infinity

        var isEmpty: Bool { low > high }

        mutating func add(_ value: Double) {
            guard value.isFinite else { return }
            low = min(low, value)
            high = max(high, value)
        }
    }

    init(_ drawing: Drawing) {
        var wide = Extent()
        var tall = Extent()
        var functions: [(DrawExpression, Drawing.Span?)] = []

        func add(_ point: CGPoint) {
            wide.add(point.x)
            tall.add(point.y)
        }

        for item in drawing.items {
            switch item.element {
            case let .curve(.function(f, on)):
                functions.append((f, on))
                if let on {
                    wide.add(on.lower)
                    wide.add(on.upper)
                }
            case let .curve(curve):
                for point in DrawingSampler.coarse(curve) { add(point) }
            case let .area(a, b, on):
                functions.append((a, on))
                functions.append((b, on))
                wide.add(on.lower)
                wide.add(on.upper)
            case let .point(a, _), let .text(a): add(a)
            case let .segment(a, b), let .vector(a, b):
                add(a)
                add(b)
            case let .line(a, b):
                if functions.isEmpty, drawing.axes == .none {
                    add(a)
                    add(b)
                } else if a.x == b.x {
                    wide.add(a.x)
                }
            case let .polygon(list), let .path(list, _): list.forEach(add)
            case let .circle(center, radius):
                add(CGPoint(x: center.x - radius, y: center.y - radius))
                add(CGPoint(x: center.x + radius, y: center.y + radius))
            case let .angle(a, b, c): [a, b, c].forEach(add)
            case let .drop(a, targets):
                add(a)
                for target in targets { add(target.foot(of: a)) }
            case let .projection(a, b, target):
                [a, b, target.foot(of: a), target.foot(of: b)].forEach(add)
                if case let .line(p, q) = target {
                    add(p)
                    add(q)
                }
            case let .interval(span, _, _):
                wide.add(span.lower)
                wide.add(span.upper)
            }
        }

        if drawing.isNumberLine {
            x = drawing.x ?? Self.numberLine(wide.low, wide.high)
            y = .init(lower: -1, upper: 1)
            return
        }

        if drawing.axes == .both, !wide.isEmpty {
            let size = max(wide.high - wide.low, abs(wide.high), abs(wide.low))
            if wide.low > 0, wide.low < size { wide.add(0) }
            if wide.high < 0, -wide.high < size { wide.add(0) }
        }

        let across: Drawing.Span
        if let x = drawing.x {
            across = x
        } else if wide.isEmpty {
            across = drawing.xInPi ? .init(lower: -2 * .pi, upper: 2 * .pi) : .init(lower: -5, upper: 5)
        } else {
            let open = functions.contains { $0.1 == nil }
            let least = open ? 4.0 : 0
            across = Self.span(wide.low, wide.high, least: least).padded(open ? 0.3 : drawing.axes == .none ? 0.16 : 0.12)
        }
        x = across

        if let y = drawing.y {
            self.y = y
            return
        }

        var values: [Double] = []
        for (f, on) in functions {
            let lower = max(across.lower, on?.lower ?? across.lower)
            let upper = min(across.upper, on?.upper ?? across.upper)
            guard upper > lower else { continue }
            for step in 0...120 {
                let value = f(lower + (upper - lower) * Double(step) / 120)
                if value.isFinite { values.append(value) }
            }
        }
        if !values.isEmpty {
            values.sort()
            let low = values[values.count / 10]
            let high = values[values.count * 9 / 10]
            let reach = max(high - low, 1e-9)
            tall.add(max(values[0], low - reach * 0.8))
            tall.add(min(values[values.count - 1], high + reach * 0.8))
        }
        if drawing.axes == .both, !tall.isEmpty {
            let size = max(tall.high - tall.low, 1e-9)
            if tall.low > 0, tall.low < size * 1.5 { tall.add(0) }
            if tall.high < 0, -tall.high < size * 1.5 { tall.add(0) }
        }
        y = tall.isEmpty ? .init(lower: -1, upper: 1) : Self.span(tall.low, tall.high, least: 0).padded(functions.isEmpty ? 0.16 : 0.12)
    }

    private static func span(_ low: Double, _ high: Double, least: Double) -> Drawing.Span {
        let span = Drawing.Span(lower: low, upper: high)
        if span.length < 1e-9 { return span.widened(to: max(least, abs(low) * 0.5, 2)) }
        return span.length < least ? span.widened(to: least) : span
    }

    private static func numberLine(_ low: Double, _ high: Double) -> Drawing.Span {
        guard low <= high else { return .init(lower: -5, upper: 5) }
        let size = max(high - low, 2)
        return Drawing.Span(lower: low, upper: high).widened(to: high - low + size)
    }
}

extension Drawing.Target {
    func foot(of point: CGPoint) -> CGPoint {
        switch self {
        case .x: return CGPoint(x: point.x, y: 0)
        case .y: return CGPoint(x: 0, y: point.y)
        case let .line(a, b):
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let length = dx * dx + dy * dy
            guard length > 0 else { return a }
            let share = ((point.x - a.x) * dx + (point.y - a.y) * dy) / length
            return CGPoint(x: a.x + dx * share, y: a.y + dy * share)
        }
    }
}

enum DrawingSampler {
    static func coarse(_ curve: Drawing.Curve) -> [CGPoint] {
        guard let on = domain(curve) else { return [] }
        return (0...160).map { curve.point(at: on.lower + on.length * Double($0) / 160) }
    }

    static func domain(_ curve: Drawing.Curve) -> Drawing.Span? {
        switch curve {
        case let .function(_, on): return on
        case let .parametric(_, _, on), let .polar(_, on): return on
        }
    }

    static func runs(_ curve: Drawing.Curve, in space: DrawingSpace) -> [[CGPoint]] {
        switch curve {
        case let .function(f, on):
            let lower = max(space.x.lower, on?.lower ?? space.x.lower)
            let upper = min(space.x.upper, on?.upper ?? space.x.upper)
            guard upper > lower else { return [] }
            return function(f, .init(lower: lower, upper: upper), in: space)
        case let .parametric(_, _, on), let .polar(_, on):
            let count = 480
            return joined((0...count).map { step in
                let point = curve.point(at: on.lower + on.length * Double(step) / Double(count))
                return point.x.isFinite && point.y.isFinite ? space.clamped(point) : nil
            })
        }
    }

    private static func function(_ f: DrawExpression, _ span: Drawing.Span, in space: DrawingSpace) -> [[CGPoint]] {
        let count = max(2, Int(span.length * space.unit.width))
        let threshold = space.y.length * 0.08
        var out: [CGPoint?] = []
        var last = (x: span.lower, y: f(span.lower))

        func place(_ x: Double, _ y: Double) {
            out.append(space.clamped(CGPoint(x: x, y: y)))
        }

        if last.y.isFinite { place(last.x, last.y) }
        for step in 1...count {
            let x = span.lower + span.length * Double(step) / Double(count)
            let y = f(x)
            if last.y.isFinite, y.isFinite {
                if abs(y - last.y) > threshold, jumps(f, last, (x, y)) { out.append(nil) }
                place(x, y)
            } else if last.y.isFinite != y.isFinite {
                let edge = edge(f, finite: y.isFinite ? x : last.x, broken: y.isFinite ? last.x : x)
                if y.isFinite { out.append(nil) }
                place(edge, f(edge))
                if y.isFinite { place(x, y) } else { out.append(nil) }
            }
            last = (x, y)
        }
        return joined(out)
    }

    private static func jumps(_ f: DrawExpression, _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Bool {
        let whole = abs(b.y - a.y)
        var (left, right) = (a, b)
        for _ in 0..<16 {
            let x = (left.x + right.x) / 2
            let y = f(x)
            guard y.isFinite else { return true }
            if abs(y - left.y) > abs(right.y - y) { right = (x, y) } else { left = (x, y) }
        }
        return abs(right.y - left.y) > whole * 0.5
    }

    private static func edge(_ f: DrawExpression, finite: Double, broken: Double) -> Double {
        var (good, bad) = (finite, broken)
        for _ in 0..<24 {
            let middle = (good + bad) / 2
            if f(middle).isFinite { good = middle } else { bad = middle }
        }
        return good
    }

    private static func joined(_ points: [CGPoint?]) -> [[CGPoint]] {
        points.split(whereSeparator: { $0 == nil }).map { $0.compactMap { $0 } }.filter { $0.count > 1 }
    }
}

struct DrawingTicks {
    let values: [Double]
    let step: Double
    let inPi: Bool

    init(_ span: Drawing.Span, pixels: Double, spacing: Double, inPi: Bool = false) {
        self.inPi = inPi
        let wanted = span.length * spacing / max(1, pixels)
        let step: Double
        if inPi {
            let ladder = [1.0 / 12, 1.0 / 6, 0.25, 0.5, 1, 2, 4, 5, 10, 20, 50, 100].map { $0 * .pi }
            step = ladder.first { $0 >= wanted } ?? Self.nice(wanted)
        } else {
            step = Self.nice(wanted)
        }
        self.step = step
        let first = (span.lower / step).rounded(.up)
        let last = (span.upper / step).rounded(.down)
        values = step > 0 && last >= first && last - first < 200 ? stride(from: first, through: last, by: 1).map { $0 * step } : []
    }

    static func nice(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 1 }
        let base = pow(10, log10(value).rounded(.down))
        return (([1.0, 2, 5, 10].first { $0 * base >= value * 0.999 }) ?? 10) * base
    }

    func label(_ value: Double) -> String {
        if inPi { return DrawNumber.pi(value) }
        return DrawNumber.text(value, digits: max(0, min(6, Int((-log10(step)).rounded(.up)))))
    }
}
