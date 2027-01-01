import SwiftUI

let sample = #"""
## **Результат**

\[x^2-5x+6=0\]

---

> [!TIP]
> Проверь *оба* корня.

<details><summary>Ход решения</summary>
1. Разложи на множители
2. Найди корни
</details>

| \(x\) | \(y\) |
|---:|:---:|
| 2 | **0** |
| 3 | `a|b` \| c |

```python
# комментарий
if x > 0:
    print("###")


```

- [x] Готово
  - [ ] Проверка
"""#

let clean = HistoryText.clean(sample)
precondition(clean == sample)
precondition(HistoryText.clean("【Ответ】\u{E200}cite\u{E202}turn0search0\u{E201}") == "【Ответ】")
let blocks = MathFormat.blocks(clean)
guard blocks.count == 9,
      case .heading(2, "**Результат**") = blocks[0],
      case .math("x^2-5x+6=0") = blocks[1],
      case .divider = blocks[2],
      case .callout(.tip, "Проверь *оба* корня.") = blocks[3],
      case .heading(3, "Ход решения") = blocks[4],
      case .list = blocks[5],
      case let .table(rows, aligns) = blocks[6],
      rows[2] == ["3", "`a|b` | c"], aligns == [.trailing, .center],
      case let .code("python", python) = blocks[7],
      python.hasPrefix("# комментарий"), python.hasSuffix("    print(\"###\")\n\n"),
      case let .list(items) = blocks[8], items.count == 2, items[1].level == 1,
      case .task(true) = items[0].marker, case .task(false) = items[1].marker
else { fatalError("Broken block sequence: \(blocks)") }

let plain = MathFormat.plain(sample)
precondition(plain.hasPrefix("Результат\n") && plain.contains("Проверь оба корня."))
precondition(plain.contains("Ход решения\n1. Разложи") && !plain.contains("---"))
precondition(plain.contains(python) && plain.contains("a|b | c"))
precondition(MathFormat.plain("**Раз** *два* ~~три~~ `четыре` [пять](https://example.com)") == "Раз два три четыре пять")
precondition(MathFormat.plain("H<sub>2</sub>O<br>м<sup>2</sup> и <mark>маркер</mark>") == "H2O\nм2 и маркер")
precondition(MathFormat.plain("`<u>` и `$x$`") == "<u> и $x$")
precondition(MathFormat.plain("`let x = y^2 + 1`") == "let x = y^2 + 1")
precondition(MathFormat.plain("Стоимость $5 и $10") == "Стоимость $5 и $10")
precondition(MathFormat.plain("## C#\r\n\r\n***\r\n#123") == "C#\n#123")
precondition(MathFormat.plain(String(repeating: "> ", count: 1000) + "OK").hasSuffix("OK"))

func rich(_ source: String) -> AttributedString { MathFormat.inline(source, size: 16) }
precondition(rich("**жирный**").inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
precondition(rich("~~зачёркнутый~~").inlinePresentationIntent?.contains(.strikethrough) == true)
precondition(rich("<u>линия</u>").underlineStyle != nil)
precondition(rich("<mark>выделение</mark>").backgroundColor != nil)
precondition(rich("`let x = 1`").font != nil)
precondition(String(rich("`x = 2`").characters).contains("\u{00a0}"))
precondition(String(rich(#"\(x_2=3\)"#).characters).contains("\u{202F}"))
precondition(rich("[документ](https://example.org/a_b?q=$v$)").link?.absoluteString == "https://example.org/a_b?q=$v$")
precondition(rich("![График](https://example.org/chart.png)").link?.host == "example.org")
precondition(rich("[link](watchgpt://ask)").link == nil)
precondition(rich("[link](javascript:alert())").link == nil)
precondition(rich("[link](https://user:pass@example.org)").link == nil)
precondition(!MathFormat.plain(#"Дано \(x^2\) и $y_1$"#).contains("$"))

let formula = MathFormat.blocks("$$\nx\n- 1\n> 2\n$$\n\n## Итог")
guard formula.count == 2, case .math = formula[0], case .heading(2, "Итог") = formula[1],
      case .heading(1, "Название") = MathFormat.blocks("Название\n===").first,
      case .text("#хештег") = MathFormat.blocks("#хештег").first,
      case .math("x^2") = MathFormat.blocks("~~~math\nx^2\n~~~").first,
      case .quote("Цитата") = MathFormat.blocks("> Цитата").first,
      case .heading(3, "Шаги") = MathFormat.blocks("<details>\n<summary>Шаги</summary>\nТекст").first,
      case .list = MathFormat.blocks("1.\tТест").first,
      case .code("swift", "let x") = MathFormat.blocks("```swift\nlet x").first,
      case .drawing(_, false) = MathFormat.blocks("```draw\nplot y = x").first,
      case let .drawing(source, true) = MathFormat.blocks("```draw\nplot y = x\n```").first,
      DrawingParser.parse(source) != nil
else { fatalError("Incorrect fallback for headings, math or fences") }

// Each prefix can be a real streaming frame, including incomplete markup.
for index in sample.indices {
    let prefix = String(sample[..<index])
    _ = MathFormat.plain(prefix)
    for block in MathFormat.blocks(prefix) {
        if case let .text(t) = block { _ = MathFormat.inline(t, size: 16, cached: false) }
    }
}
print("Rich messages passed, including \(sample.count) streaming prefixes")
