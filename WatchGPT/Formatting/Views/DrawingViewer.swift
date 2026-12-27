import SwiftUI
import WatchKit

struct DrawingViewer: View {
    let drawing: Drawing
    @State private var zoomLevel = 0.0
    @State private var center = CGSize.zero
    @State private var tracing = false
    @State private var traceIndex = 0
    @State private var position = 0.5
    @GestureState private var drag = CGSize.zero
    @FocusState private var focus: Mode?

    private enum Mode: Hashable { case zoom, trace }

    private static let zoomRange = -1.0...5.0
    private static let steps = 200.0

    private var zoom: Double { pow(2, zoomLevel) }
    private var traces: [Drawing.Item] { drawing.isNumberLine ? [] : drawing.traces }

    var body: some View {
        GeometryReader { safe in
            GeometryReader { full in
                content(size: full.size, top: safe.safeAreaInsets.top)
            }
            .ignoresSafeArea()
        }
        .background { Color.black.ignoresSafeArea() }
        .background { crown }
        .onAppear { focus = .zoom }
        .onChange(of: tracing) { _, on in focus = on ? .trace : .zoom }
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func content(size: CGSize, top: CGFloat) -> some View {
        let base = DrawingSpace.fit(drawing, in: size, insets: (top: Double(top) * 0.8, bottom: traces.isEmpty ? 12 : 34))
        let space = base.moved(center: shifted(by: drag, in: size), zoom: zoom)
        let point = tracing ? tracePoint(in: space) : nil

        return ZStack(alignment: .bottom) {
            DrawingCanvas(drawing: drawing, space: space, fontSize: 11, trace: point, traceInk: trace?.ink ?? .white)
                .contentShape(Rectangle())
                .gesture(taps(in: space))
                .simultaneousGesture(pan(in: space))
                .accessibilityLabel(DrawingSummary.text(drawing))
                .accessibilityAdjustableAction { direction in
                    zoomLevel = clampedZoom(zoomLevel + (direction == .increment ? 0.5 : -0.5))
                }
            if !traces.isEmpty { controls(point) }
        }
        .frame(width: size.width, height: size.height)
    }

    private var trace: Drawing.Item? {
        traces.isEmpty ? nil : traces[traceIndex % traces.count]
    }

    @ViewBuilder private var crown: some View {
        if tracing {
            Color.clear
                .focusable()
                .focused($focus, equals: .trace)
                .focusEffectDisabled()
                .digitalCrownRotation($position, from: 0, through: 1, by: 1 / Self.steps,
                                      sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        } else {
            Color.clear
                .focusable()
                .focused($focus, equals: .zoom)
                .focusEffectDisabled()
                .digitalCrownRotation($zoomLevel, from: Self.zoomRange.lowerBound, through: Self.zoomRange.upperBound, by: 0.05,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: false)
        }
    }

    private func controls(_ point: CGPoint?) -> some View {
        HStack(spacing: 6) {
            if tracing, let point, let trace {
                Button {
                    guard traces.count > 1 else { return }
                    WKHaptics.click()
                    traceIndex = (traceIndex + 1) % traces.count
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(trace.ink.color)
                            .frame(width: 6, height: 6)
                        Text(verbatim: "\(DrawNumber.text(point.x)); \(DrawNumber.text(point.y))")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .glassBackground(Capsule(), interactive: traces.count > 1)
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .accessibilityLabel("Точка на графике: \(DrawNumber.text(point.x)); \(DrawNumber.text(point.y))")
            }
            Spacer(minLength: 0)
            Button {
                WKHaptics.click()
                withAnimation(.snappy(duration: 0.2)) { tracing.toggle() }
            } label: {
                Image(systemName: tracing ? "xmark" : "scope")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .glassBackground(Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(tracing ? "Закончить просмотр точек" : "Точки на графике")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func domain(in space: DrawingSpace) -> Drawing.Span? {
        guard case let .curve(curve)? = trace?.element else { return nil }
        let own = DrawingSampler.domain(curve)
        guard case .function = curve else { return own }
        let lower = max(space.x.lower, own?.lower ?? -.infinity)
        let upper = min(space.x.upper, own?.upper ?? .infinity)
        return upper > lower ? .init(lower: lower, upper: upper) : nil
    }

    private func tracePoint(in space: DrawingSpace) -> CGPoint? {
        guard case let .curve(curve)? = trace?.element, let domain = domain(in: space) else { return nil }
        var value = domain.lower + domain.length * position
        if case .function = curve, !drawing.xInPi {
            let step = DrawingTicks.nice(domain.length / Self.steps)
            value = min(domain.upper, max(domain.lower, (value / step).rounded() * step))
        }
        return curve.point(at: value)
    }

    private func shifted(by translation: CGSize, in size: CGSize) -> CGSize {
        guard !tracing else { return center }
        return CGSize(width: center.width - translation.width / size.width / zoom,
                      height: center.height + (drawing.isNumberLine ? 0 : translation.height / size.height / zoom))
    }

    private func taps(in space: DrawingSpace) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.25)) {
                    if zoomLevel == 0, center == .zero {
                        zoomLevel = 1
                    } else {
                        zoomLevel = 0
                        center = .zero
                    }
                }
            }
            .exclusively(before: SpatialTapGesture().onEnded { value in
                if tracing { seek(value.location, in: space) }
            })
    }

    private func pan(in space: DrawingSpace) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($drag) { value, state, _ in state = value.translation }
            .onChanged { value in
                if tracing { seek(value.location, in: space) }
            }
            .onEnded { value in
                guard !tracing else { return }
                let next = shifted(by: value.translation, in: space.size)
                center = CGSize(width: min(5, max(-5, next.width)), height: min(5, max(-5, next.height)))
            }
    }

    private func seek(_ location: CGPoint, in space: DrawingSpace) {
        guard case let .curve(curve)? = trace?.element, let domain = domain(in: space) else { return }
        if case .function = curve {
            position = min(1, max(0, (space.world(location).x - domain.lower) / domain.length))
            return
        }
        let nearest = (0...240).min {
            distance(curve, domain, $0, location, space) < distance(curve, domain, $1, location, space)
        }
        if let nearest { position = Double(nearest) / 240 }
    }

    private func distance(_ curve: Drawing.Curve, _ domain: Drawing.Span, _ step: Int, _ location: CGPoint, _ space: DrawingSpace) -> CGFloat {
        let at = space.pixel(curve.point(at: domain.lower + domain.length * Double(step) / 240))
        return at.x.isFinite && at.y.isFinite ? hypot(at.x - location.x, at.y - location.y) : .infinity
    }

    private func clampedZoom(_ value: Double) -> Double {
        min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, value))
    }
}
