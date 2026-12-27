import SwiftUI

struct UsageView: View {
    @Environment(ChatStore.self) private var store
    @State private var refreshing = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let usage = store.usage, !usage.windows.isEmpty {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                                WindowGauge(window: window, now: context.date)
                            }
                        }
                    }
                    let showsSecondary = usage.secondary?.isWeekly == true
                        || (usage.primary?.isWeekly != true && usage.secondary != nil)
                    if let window = showsSecondary ? usage.secondary : usage.primary {
                        UsageHistoryChart(
                            days: store.usageHistory.recent(7),
                            showsSecondary: showsSecondary,
                            window: window
                        )
                    }
                    if let plan = usage.planLabel {
                        Text("ChatGPT \(plan)")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if usage.updatedAt != .distantPast {
                        let today = Calendar.current.isDateInToday(usage.updatedAt)
                        Text("Обновлено \(usage.updatedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if store.usageError != nil {
                        Label("Не удалось обновить лимиты", systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else if let error = store.usageError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else if store.usage != nil {
                    Text("Данные о лимитах недоступны")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView().padding(.top, 20)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
        .navigationTitle("Лимиты")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        refreshing = true
                        await store.refreshUsage()
                        refreshing = false
                    }
                } label: {
                    if refreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.white)
                    }
                }
                .disabled(refreshing)
                .accessibilityLabel("Обновить")
            }
        }
        .tint(Theme.control)
        .task { await store.refreshUsage() }
    }
}

private struct WindowGauge: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        let left = window.remainingPercent(at: now)
        VStack(spacing: 5) {
            UsageRing(remaining: left)
                .frame(width: 62, height: 62)
                .accessibilityHidden(true)
            Text(window.longLabel)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            resetLabel
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text("Осталось \(Theme.percent(left))"))
    }

    @ViewBuilder private var resetLabel: some View {
        if let reset = window.resetAt {
            if reset > now {
                Text("сброс \(reset.formatted(.relative(presentation: .numeric)))")
            } else {
                Text("сброшен")
            }
        }
    }
}
