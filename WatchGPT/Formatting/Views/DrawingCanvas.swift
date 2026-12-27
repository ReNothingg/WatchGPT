import SwiftUI

struct DrawingCanvas: View, Animatable {
    let drawing: Drawing
    let space: DrawingSpace
    var fontSize: CGFloat = 9
    var progress: Double = 1
    var trace: CGPoint?
    var traceInk: Drawing.Ink = .white

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            var painter = DrawingPainter(drawing: drawing, space: space, fontSize: fontSize, progress: progress)
            painter.paint(in: &context)
            if let trace { painter.paintTrace(trace, ink: traceInk, in: &context) }
        }
    }
}

struct DrawingPainter {
    let drawing: Drawing
    let space: DrawingSpace
    let fontSize: CGFloat
    let progress: Double

    private var taken: [CGRect] = []
    private var obstacles: [CGPoint] = []
    private var replacedTicks: [(at: CGFloat, horizontal: Bool)] = []

    private struct Tag {
        var text: String
        var anchor: CGPoint
        var ink: Drawing.Ink
        var distance: CGFloat
        var preferred: CGVector?
        var strong = true
    }

    private var tags: [Tag] = []

    init(drawing: Drawing, space: DrawingSpace, fontSize: CGFloat, progress: Double) {
        self.drawing = drawing
        self.space = space
        self.fontSize = fontSize
        self.progress = progress
    }

    private var origin: CGPoint {
        let zero = space.pixel(.zero)
        return CGPoint(x: min(space.size.width - 1, max(1, zero.x)), y: min(space.size.height - 1, max(1, zero.y)))
    }

    private var baseline: CGFloat { space.size.height * 0.68 }

    mutating func paint(in context: inout GraphicsContext) {
        if drawing.isNumberLine {
            paintNumberLine(in: &context)
            paintTags(in: &context)
            return
        }
        // Keep interior ticks even when the compact canvas is barely 120 points wide.
        let spacing = drawing.xInPi ? 34 : min(30, max(20, space.size.width / 5))
        let xTicks = DrawingTicks(space.x, pixels: space.size.width, spacing: spacing, inPi: drawing.xInPi)
        let yTicks = DrawingTicks(space.y, pixels: space.size.height, spacing: 24)
        if drawing.axes == .both { paintGrid(xTicks, yTicks, in: &context) }
        for item in drawing.items { if case .area = item.element { paint(item, in: &context) } }
        if drawing.axes == .both { paintAxes(in: &context) }
        for item in drawing.items { if case .area = item.element { continue } else { paint(item, in: &context) } }
        if drawing.axes == .both { paintAxisNames(in: &context) }
        paintTags(in: &context)
        if drawing.axes == .both { paintTickLabels(xTicks, yTicks, in: &context) }
    }

    func paintTrace(_ point: CGPoint, ink: Drawing.Ink, in context: inout GraphicsContext) {
        let at = space.pixel(point)
        guard at.y.isFinite else { return }
        var guides = Path()
        guides.move(to: CGPoint(x: at.x, y: origin.y))
        guides.addLine(to: at)
        guides.addLine(to: CGPoint(x: origin.x, y: at.y))
        context.stroke(guides, with: .color(ink.color.opacity(0.6)), style: .init(lineWidth: 1, dash: [3, 3]))
        context.fill(circle(at, 9), with: .color(ink.color.opacity(0.25)))
        context.fill(circle(at, 4.5), with: .color(ink.color))
        context.stroke(circle(at, 4.5), with: .color(.black), lineWidth: 1.5)
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func clear(_ path: Path, in context: GraphicsContext) {
        var eraser = context
        eraser.blendMode = .destinationOut
        eraser.fill(path, with: .color(.white))
    }

    private func paintGrid(_ xTicks: DrawingTicks, _ yTicks: DrawingTicks, in context: inout GraphicsContext) {
        guard drawing.grid else { return }
        var grid = Path()
        for value in xTicks.values {
            let x = space.pixel(CGPoint(x: value, y: 0)).x
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: space.size.height))
        }
        for value in yTicks.values {
            let y = space.pixel(CGPoint(x: 0, y: value)).y
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: space.size.width, y: y))
        }
        context.stroke(grid, with: .color(.white.opacity(0.09)), lineWidth: 0.5)
    }

    private mutating func paintAxes(in context: inout GraphicsContext) {
        let (width, height) = (space.size.width, space.size.height)
        var axes = Path()
        axes.move(to: CGPoint(x: 0, y: origin.y))
        axes.addLine(to: CGPoint(x: width - 1, y: origin.y))
        axes.move(to: CGPoint(x: width - 5, y: origin.y - 2.5))
        axes.addLine(to: CGPoint(x: width - 1, y: origin.y))
        axes.addLine(to: CGPoint(x: width - 5, y: origin.y + 2.5))
        axes.move(to: CGPoint(x: origin.x, y: height))
        axes.addLine(to: CGPoint(x: origin.x, y: 1))
        axes.move(to: CGPoint(x: origin.x - 2.5, y: 5))
        axes.addLine(to: CGPoint(x: origin.x, y: 1))
        axes.addLine(to: CGPoint(x: origin.x + 2.5, y: 5))
        context.stroke(axes, with: .color(.white.opacity(0.5)), style: .init(lineWidth: 1, lineCap: .round, lineJoin: .round))
    }

    private mutating func paintAxisNames(in context: inout GraphicsContext) {
        paintAxisName(drawing.xLabel ?? "x", near: CGPoint(x: space.size.width - 3, y: origin.y), horizontal: true, in: &context)
        paintAxisName(drawing.yLabel ?? "y", near: CGPoint(x: origin.x, y: 2), horizontal: false, in: &context)
    }

    private func crossings(_ frame: CGRect) -> Int {
        obstacles.reduce(0) { $0 + (frame.contains($1) ? 1 : 0) }
    }

    private func best(_ frames: [CGRect]) -> CGRect? {
        let bounds = CGRect(origin: .zero, size: space.size)
        return frames
            .filter { frame in bounds.contains(frame) && !taken.contains { $0.insetBy(dx: -1, dy: -1).intersects(frame) } }
            .min { crossings($0) < crossings($1) }
    }

    private mutating func paintAxisName(_ name: String, near end: CGPoint, horizontal: Bool, in context: inout GraphicsContext) {
        guard !name.isEmpty else { return }
        let text = resolved(name, color: Theme.secondaryText, size: fontSize + 1, in: context)
        let size = text.measure(in: CGSize(width: 90, height: 30))
        let frames: [CGRect]
        if horizontal {
            let left = max(0, end.x - size.width)
            frames = [end.y - size.height - 3, end.y + 3].map { CGRect(x: left, y: $0, width: size.width, height: size.height) }
        } else {
            frames = [end.x + 6, end.x - 6 - size.width].map { CGRect(x: $0, y: 0, width: size.width, height: size.height) }
        }
        guard let frame = best(frames) else { return }
        context.draw(text, in: frame)
        taken.append(frame)
    }

    private mutating func paintTickLabels(_ xTicks: DrawingTicks, _ yTicks: DrawingTicks, in context: inout GraphicsContext) {
        let marks = xTicks.values.map { ($0, true) } + yTicks.values.map { ($0, false) }
        for (value, horizontal) in marks where abs(value) > (horizontal ? xTicks : yTicks).step * 1e-6 {
            let at = space.pixel(horizontal ? CGPoint(x: value, y: 0) : CGPoint(x: 0, y: value))
            let label = (horizontal ? xTicks : yTicks).label(value)
            let text = context.resolve(Text(verbatim: label).font(.system(size: fontSize, design: .rounded)).foregroundStyle(Theme.secondaryText))
            let size = text.measure(in: CGSize(width: 80, height: 30))
            let frames: [CGRect]
            if horizontal {
                frames = [origin.y + 2, origin.y - size.height - 2].map { CGRect(x: at.x - size.width / 2, y: $0, width: size.width, height: size.height) }
            } else {
                frames = [origin.x - size.width - 3, origin.x + 3].map { CGRect(x: $0, y: at.y - size.height / 2, width: size.width, height: size.height) }
            }
            let place = horizontal ? at.x : at.y
            guard !replacedTicks.contains(where: { $0.horizontal == horizontal && abs($0.at - place) < 8 }),
                  let frame = best(frames), crossings(frame.insetBy(dx: 1, dy: 2)) < 2 else { continue }
            taken.append(frame)
            context.draw(text, in: frame)
        }
    }

    private func resolved(_ label: String, color: Color, size: CGFloat, in context: GraphicsContext) -> GraphicsContext.ResolvedText {
        context.resolve(Text(DrawingLabel.text(label, size: size)).font(.system(size: size, weight: .medium)).foregroundStyle(color))
    }

    private func trimmed(_ path: Path) -> Path {
        progress >= 1 ? path : path.trimmedPath(from: 0, to: max(0.001, progress))
    }

    private mutating func block(_ from: CGPoint, _ to: CGPoint) {
        let length = hypot(to.x - from.x, to.y - from.y)
        let count = min(120, max(1, Int(length / 5)))
        for step in 0...count {
            let share = CGFloat(step) / CGFloat(count)
            obstacles.append(CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share))
        }
    }

    private func stroke(_ path: Path, _ item: Drawing.Item, width: CGFloat, in context: inout GraphicsContext) {
        context.stroke(trimmed(path), with: .color(item.ink.color),
                       style: .init(lineWidth: width, lineCap: .round, lineJoin: .round, dash: item.dashed ? [4, 4] : []))
    }

    private mutating func paint(_ item: Drawing.Item, in context: inout GraphicsContext) {
        switch item.element {
        case let .curve(curve):
            var path = Path()
            for run in DrawingSampler.runs(curve, in: space) {
                path.addLines(run)
                for index in stride(from: 0, to: run.count, by: 5) { obstacles.append(run[index]) }
            }
            stroke(path, item, width: 2, in: &context)

        case let .area(upper, lower, on):
            let left = max(on.lower, space.x.lower)
            let right = min(on.upper, space.x.upper)
            guard right > left else { return }
            let count = max(2, Int((right - left) * space.unit.width / 1.5))
            var top: [CGPoint] = []
            var bottom: [CGPoint] = []
            for step in 0...count {
                let x = left + (right - left) * Double(step) / Double(count)
                let (a, b) = (upper(x), lower(x))
                guard a.isFinite, b.isFinite else { continue }
                top.append(space.clamped(CGPoint(x: x, y: a)))
                bottom.append(space.clamped(CGPoint(x: x, y: b)))
            }
            guard top.count > 1 else { return }
            var path = Path()
            path.addLines(top + bottom.reversed())
            path.closeSubpath()
            context.fill(path, with: .color(item.ink.color.opacity(0.28 * progress)))
            var sides = Path()
            sides.move(to: top[0])
            sides.addLine(to: bottom[0])
            sides.move(to: top[top.count - 1])
            sides.addLine(to: bottom[bottom.count - 1])
            context.stroke(sides, with: .color(item.ink.color.opacity(0.7)), style: .init(lineWidth: 1, dash: [3, 3]))
            if let label = item.label {
                let middle = top.count / 2
                tags.append(Tag(text: label, anchor: CGPoint(x: top[middle].x, y: (top[middle].y + bottom[middle].y) / 2), ink: .white, distance: 0))
            }

        case let .point(point, hollow):
            let at = space.pixel(point)
            if hollow {
                clear(circle(at, 3.5), in: context)
                context.stroke(circle(at, 3.5), with: .color(item.ink.color), lineWidth: 1.5)
            } else {
                context.fill(circle(at, 3.5), with: .color(item.ink.color))
            }
            obstacles.append(at)
            if let label = item.label { tags.append(Tag(text: label, anchor: at, ink: item.ink, distance: 7)) }

        case let .text(point):
            if let label = item.label { tags.append(Tag(text: label, anchor: space.pixel(point), ink: item.ink, distance: 0)) }

        case let .segment(a, b):
            let (from, to) = (space.clamped(a), space.clamped(b))
            line(from, to, item, width: 1.8, in: &context)
            middleTag(item, from, to)

        case let .line(a, b):
            guard let (from, to) = extended(space.pixel(a), space.pixel(b)) else { return }
            line(from, to, item, width: 1.6, in: &context)
            middleTag(item, from, to)

        case let .vector(a, b):
            let (from, to) = (space.clamped(a), space.clamped(b))
            arrow(from, to, item, width: 2.2, in: &context)
            vectorTag(item, from, to)

        case let .polygon(points):
            let corners = points.map(space.clamped)
            var path = Path()
            path.addLines(corners)
            path.closeSubpath()
            if item.filled { context.fill(path, with: .color(item.ink.color.opacity(0.2 * progress))) }
            stroke(path, item, width: 1.8, in: &context)
            for index in corners.indices { block(corners[index], corners[(index + 1) % corners.count]) }
            let middle = CGPoint(x: corners.map(\.x).reduce(0, +) / CGFloat(corners.count), y: corners.map(\.y).reduce(0, +) / CGFloat(corners.count))
            if item.labels.count == corners.count {
                for (corner, label) in zip(corners, item.labels) {
                    tags.append(Tag(text: label, anchor: corner, ink: item.ink, distance: 7,
                                    preferred: CGVector(dx: corner.x - middle.x, dy: corner.y - middle.y)))
                }
            } else if let label = item.label {
                tags.append(Tag(text: label, anchor: middle, ink: item.ink, distance: 0))
            }

        case let .path(points, smooth):
            let pixels = points.map(space.clamped)
            let path = smooth ? Self.spline(pixels) : Path { $0.addLines(pixels) }
            stroke(path, item, width: 2, in: &context)
            for index in pixels.indices.dropFirst() { block(pixels[index - 1], pixels[index]) }
            if let label = item.label, let last = pixels.last { tags.append(Tag(text: label, anchor: last, ink: item.ink, distance: 6)) }

        case let .circle(center, radius):
            let at = space.pixel(center)
            let size = CGSize(width: radius * space.unit.width, height: radius * space.unit.height)
            let path = Path(ellipseIn: CGRect(x: at.x - size.width, y: at.y - size.height, width: size.width * 2, height: size.height * 2))
            if item.filled { context.fill(path, with: .color(item.ink.color.opacity(0.2 * progress))) }
            stroke(path, item, width: 1.8, in: &context)
            for step in 0..<72 {
                let turn = Double(step) / 72 * 2 * .pi
                obstacles.append(CGPoint(x: at.x + size.width * cos(turn), y: at.y + size.height * sin(turn)))
            }
            if let label = item.label {
                tags.append(Tag(text: label, anchor: CGPoint(x: at.x + size.width * 0.71, y: at.y - size.height * 0.71), ink: item.ink,
                                distance: 6, preferred: CGVector(dx: 1, dy: -1)))
            }

        case let .angle(a, vertex, b):
            angle(space.pixel(a), space.pixel(vertex), space.pixel(b), item, in: &context)

        case let .drop(point, targets):
            let at = space.pixel(point)
            for (index, target) in targets.enumerated() {
                let foot = space.pixel(target.foot(of: point))
                guide(at, foot, item.ink, in: &context)
                context.fill(circle(foot, 2.5), with: .color(item.ink.color))
                let label: String
                if item.labels.indices.contains(index) {
                    label = item.labels[index]
                } else if case .line = target {
                    continue
                } else {
                    label = DrawNumber.text(target == .x ? point.x : point.y)
                }
                if target == .x { replacedTicks.append((foot.x, true)) }
                if target == .y { replacedTicks.append((foot.y, false)) }
                tags.append(Tag(text: label, anchor: foot, ink: item.ink, distance: 3, preferred: outward(target, from: at, foot: foot)))
            }

        case let .projection(a, b, target):
            let (from, to) = (space.pixel(a), space.pixel(b))
            let (start, end) = (space.pixel(target.foot(of: a)), space.pixel(target.foot(of: b)))
            if case let .line(p, q) = target {
                var axis = item
                axis.ink = .gray
                axis.dashed = false
                line(space.pixel(p), space.pixel(q), axis, width: 1.2, in: &context)
            }
            guide(from, start, item.ink, in: &context)
            guide(to, end, item.ink, in: &context)
            if hypot(end.x - start.x, end.y - start.y) < 3 {
                context.fill(circle(start, 3), with: .color(item.ink.color))
            } else {
                arrow(start, end, item, width: 3, in: &context)
            }
            if let label = item.label {
                let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                let source = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                tags.append(Tag(text: label, anchor: middle, ink: item.ink, distance: 6, preferred: outward(target, from: source, foot: middle)))
            }

        case .interval: break
        }
    }

    private func outward(_ target: Drawing.Target, from source: CGPoint, foot: CGPoint) -> CGVector {
        let away = CGVector(dx: foot.x - source.x, dy: foot.y - source.y)
        if abs(away.dx) + abs(away.dy) > 1 { return away }
        return target == .y ? CGVector(dx: -1, dy: 0) : CGVector(dx: 0, dy: 1)
    }

    private func guide(_ from: CGPoint, _ to: CGPoint, _ ink: Drawing.Ink, in context: inout GraphicsContext) {
        guard hypot(to.x - from.x, to.y - from.y) > 2 else { return }
        let path = Path { $0.addLines([from, to]) }
        context.stroke(trimmed(path), with: .color(ink.color.opacity(0.75)), style: .init(lineWidth: 1, dash: [3, 3]))
    }

    private mutating func line(_ from: CGPoint, _ to: CGPoint, _ item: Drawing.Item, width: CGFloat, in context: inout GraphicsContext) {
        stroke(Path { $0.addLines([from, to]) }, item, width: width, in: &context)
        block(from, to)
    }

    private mutating func arrow(_ from: CGPoint, _ to: CGPoint, _ item: Drawing.Item, width: CGFloat, in context: inout GraphicsContext) {
        let tip = CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        let length = hypot(tip.x - from.x, tip.y - from.y)
        guard length > 1 else { return }
        let direction = CGVector(dx: (tip.x - from.x) / length, dy: (tip.y - from.y) / length)
        let head = min(8, length * 0.6)
        let neck = CGPoint(x: tip.x - direction.dx * head, y: tip.y - direction.dy * head)
        let shaft = Path { $0.addLines([from, CGPoint(x: neck.x + direction.dx, y: neck.y + direction.dy)]) }
        context.stroke(shaft, with: .color(item.ink.color), style: .init(lineWidth: width, lineCap: .round, dash: item.dashed ? [4, 4] : []))
        let half = head * 0.5
        let wings = Path {
            $0.addLines([tip, CGPoint(x: neck.x - direction.dy * half, y: neck.y + direction.dx * half),
                         CGPoint(x: neck.x + direction.dy * half, y: neck.y - direction.dx * half)])
            $0.closeSubpath()
        }
        context.fill(wings, with: .color(item.ink.color))
        block(from, tip)
    }

    private mutating func middleTag(_ item: Drawing.Item, _ from: CGPoint, _ to: CGPoint) {
        guard let label = item.label else { return }
        let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        tags.append(Tag(text: label, anchor: middle, ink: item.ink, distance: 6, preferred: CGVector(dx: from.y - to.y, dy: to.x - from.x)))
    }

    private mutating func vectorTag(_ item: Drawing.Item, _ from: CGPoint, _ to: CGPoint) {
        guard let label = item.label else { return }
        let anchor = CGPoint(x: from.x + (to.x - from.x) * 0.8, y: from.y + (to.y - from.y) * 0.8)
        let side: CGFloat = to.x >= from.x ? 1 : -1
        tags.append(Tag(text: label, anchor: anchor, ink: item.ink, distance: 7,
                        preferred: CGVector(dx: (to.y - from.y) * side, dy: (from.x - to.x) * side)))
    }

    private mutating func angle(_ a: CGPoint, _ vertex: CGPoint, _ b: CGPoint, _ item: Drawing.Item, in context: inout GraphicsContext) {
        let (first, second) = (hypot(a.x - vertex.x, a.y - vertex.y), hypot(b.x - vertex.x, b.y - vertex.y))
        guard first > 1, second > 1 else { return }
        let u = CGVector(dx: (a.x - vertex.x) / first, dy: (a.y - vertex.y) / first)
        let v = CGVector(dx: (b.x - vertex.x) / second, dy: (b.y - vertex.y) / second)
        let radius = min(15, min(first, second) * 0.4)
        var path = Path()
        if abs(u.dx * v.dx + u.dy * v.dy) < 0.01 {
            let side = radius * 0.6
            path.addLines([CGPoint(x: vertex.x + u.dx * side, y: vertex.y + u.dy * side),
                           CGPoint(x: vertex.x + (u.dx + v.dx) * side, y: vertex.y + (u.dy + v.dy) * side),
                           CGPoint(x: vertex.x + v.dx * side, y: vertex.y + v.dy * side)])
        } else {
            let start = atan2(u.dy, u.dx)
            var turn = atan2(v.dy, v.dx) - start
            if turn > .pi { turn -= 2 * .pi }
            if turn < -.pi { turn += 2 * .pi }
            let points = (0...24).map { step -> CGPoint in
                let direction = start + turn * CGFloat(step) / 24
                return CGPoint(x: vertex.x + cos(direction) * radius, y: vertex.y + sin(direction) * radius)
            }
            path.addLines(points)
            obstacles.append(contentsOf: points)
        }
        stroke(path, item, width: 1.5, in: &context)
        if let label = item.label {
            let middle = CGVector(dx: u.dx + v.dx, dy: u.dy + v.dy)
            let length = max(0.001, hypot(middle.dx, middle.dy))
            tags.append(Tag(text: label, anchor: CGPoint(x: vertex.x + middle.dx / length * radius, y: vertex.y + middle.dy / length * radius),
                            ink: item.ink, distance: min(24, max(4, 14 / max(0.2, length) - radius)), preferred: middle))
        }
    }

    private func extended(_ a: CGPoint, _ b: CGPoint) -> (CGPoint, CGPoint)? {
        let (dx, dy) = (b.x - a.x, b.y - a.y)
        guard abs(dx) + abs(dy) > 0.0001 else { return nil }
        var (low, high) = (-CGFloat.infinity, CGFloat.infinity)
        for (start, delta, limit) in [(a.x, dx, space.size.width), (a.y, dy, space.size.height)] {
            if abs(delta) < 0.0001 {
                if start < 0 || start > limit { return nil }
                continue
            }
            let (first, second) = (-start / delta, (limit - start) / delta)
            low = max(low, min(first, second))
            high = min(high, max(first, second))
        }
        guard low < high else { return nil }
        return (CGPoint(x: a.x + dx * low, y: a.y + dy * low), CGPoint(x: a.x + dx * high, y: a.y + dy * high))
    }

    private static func spline(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for index in 0..<(points.count - 1) {
                let before = points[max(0, index - 1)]
                let (from, to) = (points[index], points[index + 1])
                let after = points[min(points.count - 1, index + 2)]
                path.addCurve(to: to,
                              control1: CGPoint(x: from.x + (to.x - before.x) / 6, y: from.y + (to.y - before.y) / 6),
                              control2: CGPoint(x: to.x - (after.x - from.x) / 6, y: to.y - (after.y - from.y) / 6))
            }
        }
    }

    private mutating func paintTags(in context: inout GraphicsContext) {
        guard progress > 0.6 else { return }
        context.opacity = min(1, (progress - 0.6) / 0.4)
        for tag in tags {
            let text = resolved(tag.text, color: tag.ink.color, size: fontSize + 2, in: context)
            let size = text.measure(in: CGSize(width: space.size.width * 0.7, height: 60))
            let frame = position(tag, size)
            guard frame.intersects(CGRect(origin: .zero, size: space.size)) else { continue }
            clear(Path(roundedRect: frame.insetBy(dx: -1, dy: 1), cornerRadius: 2), in: context)
            context.draw(text, in: frame)
            taken.append(frame)
        }
        context.opacity = 1
    }

    private func position(_ tag: Tag, _ size: CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: space.size)
        guard bounds.insetBy(dx: -4, dy: -4).contains(tag.anchor) else {
            return CGRect(x: tag.anchor.x, y: tag.anchor.y, width: size.width, height: size.height)
        }
        if tag.distance == 0 {
            return CGRect(x: tag.anchor.x - size.width / 2, y: tag.anchor.y - size.height / 2, width: size.width, height: size.height)
        }
        let wanted = tag.preferred.map { atan2($0.dy, $0.dx) } ?? -.pi / 4
        var best = CGRect.zero
        var bestCost = CGFloat.infinity
        for ring in 0..<2 {
            for step in 0..<12 {
                let direction = wanted + CGFloat(step) * .pi / 6
                let (dx, dy) = (cos(direction), sin(direction))
                let reach = tag.distance + CGFloat(ring) * 7
                let center = CGPoint(x: tag.anchor.x + dx * (reach + size.width / 2 * abs(dx)),
                                     y: tag.anchor.y + dy * (reach + size.height / 2 * abs(dy)))
                let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
                let turn = CGFloat(min(step, 12 - step))
                var cost = turn * (tag.preferred == nil ? 0.15 : 0.5) + CGFloat(ring) * 1.5
                if !bounds.contains(frame) { cost += 40 }
                for other in taken where other.insetBy(dx: -1, dy: 0).intersects(frame) { cost += 30 }
                guard cost < bestCost else { continue }
                let core = frame.insetBy(dx: 0, dy: size.height * 0.15)
                for point in obstacles where core.contains(point) { cost += 2 }
                if cost < bestCost {
                    bestCost = cost
                    best = frame
                }
            }
        }
        return best
    }

    private mutating func paintNumberLine(in context: inout GraphicsContext) {
        let width = space.size.width
        let base = baseline
        func at(_ value: Double) -> CGFloat { min(width - 8, max(0, space.pixel(CGPoint(x: value, y: 0)).x)) }

        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: base))
        axis.addLine(to: CGPoint(x: width - 1, y: base))
        axis.move(to: CGPoint(x: width - 5, y: base - 2.5))
        axis.addLine(to: CGPoint(x: width - 1, y: base))
        axis.addLine(to: CGPoint(x: width - 5, y: base + 2.5))
        context.stroke(axis, with: .color(.white.opacity(0.6)), style: .init(lineWidth: 1.2, lineCap: .round, lineJoin: .round))

        var levels: [Drawing.Ink] = []
        var ends: [(Double, Bool, Drawing.Ink)] = []
        for item in drawing.items {
            guard case let .interval(span, closedLower, closedUpper) = item.element else { continue }
            if !levels.contains(item.ink) { levels.append(item.ink) }
            let level = CGFloat(levels.firstIndex(of: item.ink) ?? 0)
            let top = max(4, base - 14 - level * 10)
            let (left, right) = (at(span.lower), at(span.upper))
            context.fill(Path(CGRect(x: left, y: top, width: (right - left) * progress, height: base - top)), with: .color(item.ink.color.opacity(0.16)))
            var rail = Path()
            if span.lower.isFinite { rail.move(to: CGPoint(x: left, y: base)); rail.addLine(to: CGPoint(x: left, y: top)) } else { rail.move(to: CGPoint(x: left, y: top)) }
            rail.addLine(to: CGPoint(x: right, y: top))
            if span.upper.isFinite { rail.addLine(to: CGPoint(x: right, y: base)) }
            stroke(rail, item, width: 1.8, in: &context)
            if span.lower.isFinite { ends.append((span.lower, closedLower, item.ink)) }
            if span.upper.isFinite { ends.append((span.upper, closedUpper, item.ink)) }
            if let label = item.label {
                tags.append(Tag(text: label, anchor: CGPoint(x: (left + right) / 2, y: top), ink: item.ink, distance: 3, preferred: CGVector(dx: 0, dy: -1)))
            }
        }
        for item in drawing.items {
            guard case let .point(point, hollow) = item.element else { continue }
            ends.append((point.x, !hollow, item.ink))
        }
        for (value, closed, ink) in ends {
            let center = CGPoint(x: at(value), y: base)
            if closed {
                context.fill(circle(center, 4), with: .color(ink.color))
            } else {
                clear(circle(center, 4), in: context)
            }
            context.stroke(circle(center, 4), with: .color(ink.color), lineWidth: 1.6)
        }
        for value in Set(ends.map(\.0)).sorted() {
            let text = context.resolve(Text(verbatim: drawing.xInPi ? DrawNumber.pi(value) : DrawNumber.text(value))
                .font(.system(size: fontSize + 2, weight: .medium, design: .rounded)).foregroundStyle(Theme.accent))
            let size = text.measure(in: CGSize(width: 80, height: 30))
            let x = min(width - size.width, max(0, at(value) - size.width / 2))
            var frame = CGRect(x: x, y: base + 6, width: size.width, height: size.height)
            if taken.contains(where: { $0.insetBy(dx: -2, dy: 0).intersects(frame) }) { frame.origin.y += size.height * 0.85 }
            context.draw(text, in: frame)
            taken.append(frame)
        }
        paintAxisName(drawing.xLabel ?? "x", near: CGPoint(x: width - 1, y: base), horizontal: true, in: &context)
    }
}
