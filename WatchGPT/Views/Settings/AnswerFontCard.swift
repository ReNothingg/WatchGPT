import Charts
import SwiftUI

struct AnswerFontCard: View {
    @Binding var scale: Double
    @State private var showFormats = false

    private var isDefault: Bool { abs(scale - 1) < 0.001 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Шрифт ответа")
                    .font(.footnote)
                Spacer(minLength: 4)
                Text(Theme.percent(scale * 100))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isDefault ? Theme.secondaryText : Theme.accent)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !isDefault else { return }
                withAnimation(.snappy(duration: 0.2)) { scale = 1 }
                WKHaptics.click()
            }
            MarkdownText(text: String(localized: "Так будет выглядеть ответ."), scale: scale)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            FontScaleSlider(scale: $scale)
            Button {
                showFormats = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "textformat")
                    Text("Примеры оформления")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.link)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showFormats) {
                ScrollView {
                    MarkdownText(text: Self.example, scale: scale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 12)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassBackground(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .animation(.snappy(duration: 0.2), value: scale)
    }

    private static let example = Locale.current.language.languageCode?.identifier == "ru" ? #"""
    ## Корни уравнения
    **Ответ** · \(x_1=2\), \(x_2=3\)

    \[x^2-5x+6=0\]

    1. Разложим на множители.
    \[(x-2)(x-3)=0\]
    2. Приравняем *каждый* множитель к нулю.

    > [!TIP]
    > Нажми на график, чтобы проверить корни.

    ```draw
    x: 0..5
    y: -1..4
    plot y = x^2 - 5x + 6
    point (2, 0) "2" green
    point (3, 0) "3" green
    ```

    ---

    ### Проверка
    | \(x\) | \(x^2\) | \(y\) |
    |:---:|:---:|:---:|
    | 2 | 4 | **0** |
    | 3 | 9 | **0** |

    - [x] Оба корня подходят
    - [ ] Проверить `x = 2`

    ```python
    x = 2
    y = x*x-5*x+6
    print(y)
    ```

    > <mark>Корень</mark> — значение, при котором функция равна нулю.

    [Теорема Виета](https://ru.wikipedia.org/wiki/Теорема_Виета)
    """# : #"""
    ## Quadratic roots
    **Answer** · \(x_1=2\), \(x_2=3\)

    \[x^2-5x+6=0\]

    1. Factor the expression.
    \[(x-2)(x-3)=0\]
    2. Set *each* factor to zero.

    > [!TIP]
    > Tap the graph to see where it crosses the \(x\)-axis.

    ```draw
    x: 0..5
    y: -1..4
    plot y = x^2 - 5x + 6
    point (2, 0) "2" green
    point (3, 0) "3" green
    ```

    ---

    ### Check
    | \(x\) | \(x^2\) | \(y\) |
    |:---:|:---:|:---:|
    | 2 | 4 | **0** |
    | 3 | 9 | **0** |

    - [x] Both roots work
    - [ ] Test `x = 2`

    ```python
    x = 2
    y = x*x-5*x+6
    print(y)
    ```

    > A <mark>root</mark> is a value where the function equals zero.

    [Vieta’s formulas](https://en.wikipedia.org/wiki/Vieta%27s_formulas)
    """#
}

struct FontScaleSlider: View {
    @Binding var scale: Double

    private let range = ChatStore.answerFontRange
    private let step = ChatStore.answerFontStep

    private var fraction: Double {
        (scale - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    var body: some View {
        HStack(spacing: 6) {
            stepButton(icon: "textformat.size.smaller", label: String(localized: "Уменьшить шрифт"), delta: -step)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.raised)
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(10, width * fraction))
                    Circle()
                        .fill(Theme.onAccent)
                        .frame(width: 10, height: 10)
                        .offset(x: max(0, width * fraction - 10))
                }
                .frame(height: 10)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard width > 0 else { return }
                            let t = min(max(value.location.x / width, 0), 1)
                            set(range.lowerBound + t * (range.upperBound - range.lowerBound))
                        }
                )
            }
            .frame(height: 32)
            stepButton(icon: "textformat.size.larger", label: String(localized: "Увеличить шрифт"), delta: step)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Шрифт ответа")
        .accessibilityValue(Theme.percent(scale * 100))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(scale + step)
            case .decrement: set(scale - step)
            @unknown default: break
            }
        }
    }

    private func set(_ value: Double) {
        let next = ChatStore.clampedFontScale(value)
        guard abs(next - scale) > 0.001 else { return }
        scale = next
        WKHaptics.click()
    }

    private func stepButton(icon: String, label: String, delta: Double) -> some View {
        let enabled = range.contains(((scale + delta) * 100).rounded() / 100)
        return Button {
            set(scale + delta)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? .white : Theme.secondaryText.opacity(0.5))
                .frame(width: 32, height: 32)
                .glassBackground(Circle(), fill: Theme.raised, interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct AnswerDrawingSizeCard: View {
    @AppStorage(AnswerDrawingSize.key) private var selection = AnswerDrawingSize.compact

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Размер рисунков")
                .font(.footnote)
            HStack(spacing: 4) {
                ForEach(AnswerDrawingSize.allCases, id: \.self) { size in
                    let selected = selection == size
                    Button {
                        guard !selected else { return }
                        selection = size
                        WKHaptics.click()
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: size == .compact ? 13 : 19))
                                .frame(height: 22)
                            Text(size.title)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(selected ? Theme.onAccent : Theme.accent)
                        .background(selected ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(PressableStyle(scale: 0.96))
                    .accessibilityLabel(size.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(9)
        .glassBackground(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
