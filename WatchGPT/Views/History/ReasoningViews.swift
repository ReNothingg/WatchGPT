import SwiftUI

struct ReasoningSummary: View {
    @Environment(ChatStore.self) private var store
    @State private var showingDetails = false
    let reasoning: Reasoning

    var body: some View {
        let singleStep = reasoning.steps.count == 1 ? reasoning.steps.first : nil
        let tool = reasoning.seconds == nil && singleStep?.icon != nil ? singleStep : nil
        ReasoningDisclosure(
            title: tool?.title ?? ReasoningFormat.title(seconds: reasoning.seconds),
            icon: singleStep?.icon ?? "sparkles",
            steps: reasoning.steps,
            fontScale: store.answerFontScale
        ) {
            showingDetails = true
        }
        .sheet(isPresented: $showingDetails) {
            ReasoningReader(steps: reasoning.steps, fontScale: store.answerFontScale)
        }
    }
}

struct ReasoningDisclosure: View {
    let title: String
    let icon: String
    let steps: [ReasoningStep]
    let fontScale: Double
    var showsLatest = false
    var isActive = false
    var startedAt: Date?
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if steps.isEmpty {
                label
            } else {
                Button {
                    WKHaptics.click()
                    open()
                } label: {
                    label
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .accessibilityHint("Открывает все шаги ответа")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsLatest ? steps.last?.id : nil)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            if showsLatest, let latest = steps.last {
                let text = latest.title.isEmpty || latest.title == title ? latest.detail : latest.title
                if let firstLine = text.split(whereSeparator: \.isNewline).first {
                    HStack(alignment: .top, spacing: 6) {
                        StepNumber(number: steps.count, active: isActive)
                        MarkdownText(text: String(firstLine), style: .footnote, scale: fontScale, live: isActive)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .id(latest.id)
                    .transition(.opacity)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var header: some View {
        HStack(spacing: 6) {
            if isActive && icon == "sparkles" {
                ThoughtConstellation()
            } else {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: isActive ? 20 : 15)
                    .symbolEffect(.pulse, isActive: isActive && !reduceMotion)
                    .accessibilityHidden(true)
            }
            if isActive {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.link)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                MarkdownText(text: title, scale: fontScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let startedAt {
                Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
                    .font(.caption2.monospacedDigit())
                    .fixedSize()
            }
            if !steps.isEmpty {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.leading)
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }
}

private struct ThoughtConstellation: View {
    var body: some View {
        LiveTimeline(role: .status, fps: 12) { date in
            Canvas { context, size in
                let t = date.timeIntervalSinceReferenceDate * 2.2
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                var links = Path()
                for index in 0..<4 {
                    let phase = Double(index) * .pi / 2
                    let angle = phase + 0.32 * sin(t) + 0.4
                    let pulse = 0.5 + 0.5 * cos(t * 1.6 - phase)
                    let radius = 6 + 2 * pulse
                    let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                    links.move(to: center)
                    links.addLine(to: point)
                    let dot = CGRect(origin: point, size: .zero).insetBy(dx: -1.7, dy: -1.7)
                    context.fill(Path(ellipseIn: dot), with: .color(Theme.link.opacity(0.5 + 0.5 * pulse)))
                }
                context.stroke(links, with: .color(Theme.link.opacity(0.6)), lineWidth: 1)
                let core = CGRect(origin: center, size: .zero).insetBy(dx: -2.4, dy: -2.4)
                context.fill(Path(ellipseIn: core), with: .color(.white))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

private struct StepNumber: View {
    let number: Int
    let active: Bool

    var body: some View {
        Text(number, format: .number)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .minimumScaleFactor(0.65)
            .foregroundStyle(active ? Theme.onAccent : Theme.accent)
            .frame(width: 20, height: 20)
            .background(active ? Theme.link : Theme.raised, in: Circle())
            .accessibilityLabel("Шаг \(number)")
    }
}

struct ReasoningReader: View {
    let steps: [ReasoningStep]
    let fontScale: Double
    var isActive = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        let last = index == steps.count - 1
                        HStack(alignment: .top, spacing: 6) {
                            StepNumber(number: index + 1, active: isActive && last)
                            VStack(alignment: .leading, spacing: 4) {
                                if !step.title.isEmpty {
                                    MarkdownText(text: step.title, scale: fontScale)
                                        .fontWeight(.semibold)
                                }
                                if !step.detail.isEmpty {
                                    MarkdownText(text: step.detail, scale: fontScale, live: isActive && last)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.bottom, last ? 0 : 14)
                        .background(alignment: .leading) {
                            if !last {
                                Rectangle()
                                    .fill(Theme.track)
                                    .frame(width: 1)
                                    .padding(.leading, 9.5)
                                    .padding(.top, 20)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 16)
            }
            .navigationTitle("Ход ответа")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Закрыть")
                }
            }
        }
        .presentationBackground(.black)
    }
}

enum ReasoningFormat {
    static func title(seconds: Int?) -> String {
        guard let seconds else { return String(localized: "Ход ответа") }
        return String(localized: "Думал \(duration(seconds))")
    }

    static func steps(from text: String) -> [ReasoningStep] {
        var steps: [ReasoningStep] = []
        var title = ""
        var lines: [Substring] = []
        var inCode = false

        func appendStep() {
            let detail = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty || !detail.isEmpty {
                steps.append(ReasoningStep(id: steps.count, title: title, detail: detail))
            }
            title = ""
            lines.removeAll(keepingCapacity: true)
        }

        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
            } else if !inCode {
                if let heading = heading(trimmed) {
                    appendStep()
                    title = heading
                    continue
                }
                if trimmed.isEmpty && title.isEmpty {
                    appendStep()
                    continue
                }
            }
            lines.append(line)
        }
        appendStep()
        return steps
    }

    private static func heading(_ text: String) -> String? {
        if text.count > 4, text.hasPrefix("**"), text.hasSuffix("**") {
            let title = text.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty && !title.contains("**") { return title }
        }
        let markers = text.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(markers), text.dropFirst(markers).first == " " else { return nil }
        let title = text.dropFirst(markers).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    private static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return String(localized: "\(max(1, seconds)) с") }
        if seconds < 3600 {
            let rest = seconds % 60
            return rest == 0 ? String(localized: "\(seconds / 60) мин") : String(localized: "\(seconds / 60) мин \(rest) с")
        }
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? String(localized: "\(seconds / 3600) ч") : String(localized: "\(seconds / 3600) ч \(minutes) мин")
    }
}
