import SwiftUI

struct PhotoSolutionView: View {
    let solution: PhotoSolution
    var fontScale: Double = 1
    @Environment(\.dismiss) private var dismiss
    @FocusState private var readerFocused: Bool
    @State private var position = 0.0

    private var page: Int { min(max(0, Int(position.rounded())), solution.pages.count - 1) }
    private var isResult: Bool { solution.hasSteps && page == 0 }
    private var usesLargeText: Bool { isResult || (!solution.hasSteps && solution.pages[page].count < 52) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                answerCard
                if solution.hasSteps { pageControls }
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 4)
            .focusable(solution.hasSteps)
            .focused($readerFocused)
            .digitalCrownRotation($position, from: 0, through: Double(max(1, solution.pages.count - 1)), by: 1,
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .onAppear { readerFocused = solution.hasSteps }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(Theme.accent)
                    }
                    .accessibilityLabel("Закрыть")
                }
            }
        }
        .tint(Theme.control)
        .presentationBackground(.black)
    }

    private var title: String {
        if isResult { return String(localized: "Ответ") }
        if solution.hasSteps { return String(localized: "Шаг \(page) из \(solution.pages.count - 1)") }
        return String(localized: "Решение")
    }

    private var answerCard: some View {
        GeometryReader { geometry in
            ScrollView {
                MarkdownText(text: solution.pages[page], scale: fontScale * (usesLargeText ? 1.55 : 1))
                    .multilineTextAlignment(usesLargeText ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: usesLargeText ? .center : .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minHeight: geometry.size.height, alignment: usesLargeText ? .center : .topLeading)
                    .accessibilityIdentifier("photo.solution.page")
            }
            .id(page)
            .background(Theme.surfaceDim, in: RoundedRectangle(cornerRadius: 17))
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay {
                RoundedRectangle(cornerRadius: 17)
                    .strokeBorder(.white.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var pageControls: some View {
        HStack(spacing: 6) {
            pageButton(-1, icon: "chevron.left", label: String(localized: "Назад"))
            Text("\(page + 1) / \(solution.pages.count)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Страница \(page + 1) из \(solution.pages.count)")
            pageButton(1, icon: "chevron.right", label: String(localized: "Дальше"))
        }
    }

    private func pageButton(_ step: Int, icon: String, label: String) -> some View {
        let target = page + step
        let enabled = solution.pages.indices.contains(target)
        return Button {
            position = Double(target)
            readerFocused = true
            WKHaptics.click()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 42, height: 34)
                .foregroundStyle(enabled ? Theme.accent : Theme.secondaryText)
                .background(Theme.surface, in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

#Preview {
    if let solution = PhotoSolution(message: ChatMessage(role: .assistant, text: "\\(x_1 = 2,\\; x_2 = \\frac{1}{2}\\)\n---\nДискриминант равен 9.\n---\nПодставляем 3 и −3 в формулу.", photoSolution: true)) {
        PhotoSolutionView(solution: solution)
    }
}
