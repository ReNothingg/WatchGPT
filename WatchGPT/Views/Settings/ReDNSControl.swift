import SwiftUI

struct ReDNSControl: View {
    private let dns = ReDNS.shared
    @State private var checking = false
    @State private var result: LocalizedStringKey?
    var onSwitch: () -> Void = {}

    var body: some View {
        SettingsCard {
            Toggle("ReDNS", isOn: Binding(get: { dns.enabled }, set: { value in
                result = nil
                dns.setEnabled(value)
                onSwitch()
            }))
            .font(.footnote.weight(.semibold))
            .tint(Theme.accent)
            .disabled(!dns.configured)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if !dns.configured {
                Text("Ключ ReDNS не установлен")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .padding(.bottom, 8)
            } else if dns.enabled {
                CardDivider()
                Button { checking = true } label: {
                    HStack(spacing: 5) {
                        if checking { Spinner(size: 12, lineWidth: 1.5) }
                        Text(checking ? "Проверяю…" : "Проверить вход")
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .disabled(checking)
                .task(id: checking) {
                    guard checking else { return }
                    defer { checking = false }
                    do {
                        result = nil
                        try await dns.check()
                        guard !Task.isCancelled else { return }
                        result = "Вход и ChatGPT доступны через ReDNS"
                    } catch ReDNS.CheckError.unverified {
                        result = "Серверы доступны. Туннель ReDNS не подтверждён."
                    } catch ReDNS.CheckError.denied {
                        result = "Сервер отклонил запрос. Проверьте доступ ReDNS."
                    } catch ReDNS.CheckError.unavailable {
                        result = "Сервис OpenAI не ответил как ожидалось."
                    } catch {
                        guard !Task.isCancelled else { return }
                        switch (error as? URLError)?.code {
                        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                            result = "Соединение прервано. Повторите проверку."
                        case .secureConnectionFailed:
                            result = "Ошибка TLS. Проверьте сеть часов."
                        default:
                            result = "Не удалось подключиться к ReDNS."
                        }
                    }
                }
                if let result {
                    Text(result)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)
                }
            }
        }
    }
}
