import SwiftUI

struct UsageRing: View {
    let remaining: Double
    private let lineWidth: CGFloat = 5

    var body: some View {
        let color = Theme.usageColor(remaining)
        ZStack {
            Circle().strokeBorder(color.opacity(0.22), lineWidth: lineWidth)
            if remaining > 0 {
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: remaining / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            label
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .monospacedDigit()
                .padding(lineWidth + 1)
        }
        .foregroundStyle(color)
        .animation(.easeInOut, value: remaining)
    }

    private var label: Text {
        Text("\(Int(remaining.rounded()))")
            .font(.system(size: 24, weight: .semibold, design: .rounded))
        + Text("%")
            .font(.system(size: 17, weight: .semibold, design: .rounded))
    }
}
