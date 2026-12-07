import SwiftUI
import UIKit

enum AttachmentSource: Hashable {
    case local(String)
    case remote(RemoteImage, conversationID: String)
}

struct AttachmentViewer: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let source: AttachmentSource
    @State private var picture: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    @State private var showsBack = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let picture {
                AttachmentCanvas(picture: picture, showsBack: $showsBack)
                    .ignoresSafeArea()
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.title2)
                        .accessibilityHidden(true)
                    Text("Не удалось загрузить фото")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    if case .remote = source {
                        Button("Повторить") {
                            failed = false
                            attempt += 1
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                }
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Загрузка фото")
            }
            if showsBack || picture == nil {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Назад")
                .padding(.leading, 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar, .bottomBar)
        .persistentSystemOverlays(.hidden)
        .accessibilityAction(named: Text("Назад")) { dismiss() }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        switch source {
        case let .local(name):
            let image = await Task.detached(priority: .userInitiated) {
                Attachments.thumbnail(name, maxPixels: Attachments.maxPixels)
            }.value
            guard !Task.isCancelled else { return }
            if let image {
                picture = UIImage(cgImage: image)
            } else {
                failed = true
            }
        case let .remote(image, conversationID):
            picture = store.gptHistory.cachedImage(image)
            do {
                picture = try await store.gptHistory.image(image, conversationID: conversationID, maxPixel: Attachments.maxPixels)
            } catch {
                guard !Task.isCancelled, !GPTHistory.isCancellation(error) else { return }
                failed = picture == nil
            }
        }
    }
}

private struct AttachmentCanvas: View {
    let picture: UIImage
    @Binding var showsBack: Bool
    @State private var zoom = 1.0
    @State private var center = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @FocusState private var crownFocused: Bool

    private static let minZoom = 1.0
    private static let maxZoom = 4.0

    var body: some View {
        GeometryReader { geometry in
            let fitted = AttachmentViewport.fit(picture.size, in: geometry.size)
            let fill = AttachmentViewport.fillZoom(for: fitted, in: geometry.size)
            let limits = AttachmentViewport.limits(for: fitted, in: geometry.size, zoom: zoom)
            let offset = AttachmentViewport.offset(center: center, translation: drag, limits: limits)

            Image(uiImage: picture)
                .resizable()
                .frame(width: fitted.width, height: fitted.height)
                .scaleEffect(zoom)
                .offset(offset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .contentShape(Rectangle())
                .gesture(taps(fill: fill))
                .simultaneousGesture(pan(limits: limits))
                .accessibilityLabel("Изображение")
                .accessibilityValue(zoom.formatted(.percent.precision(.fractionLength(0))))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: setZoom(zoom + 0.5)
                    case .decrement: setZoom(zoom - 0.5)
                    @unknown default: break
                    }
                }
        }
        .focusable()
        .focused($crownFocused)
        .focusEffectDisabled()
        .digitalCrownRotation($zoom, from: Self.minZoom, through: Self.maxZoom, by: 0.1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: false)
        .onAppear { crownFocused = true }
        .onChange(of: zoom) { old, value in
            if value <= Self.minZoom { center = .zero }
            if (old <= Self.minZoom) != (value <= Self.minZoom) {
                showsBack = value <= Self.minZoom
            }
        }
    }

    private func taps(fill: Double) -> some Gesture {
        TapGesture(count: 2)
            .onEnded { setZoom(zoom > Self.minZoom ? Self.minZoom : fill) }
            .exclusively(before: TapGesture().onEnded { showsBack.toggle() })
    }

    private func pan(limits: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                let offset = AttachmentViewport.offset(center: center, translation: value.translation, limits: limits)
                center = CGSize(width: limits.width == 0 ? 0 : offset.width / limits.width,
                                height: limits.height == 0 ? 0 : offset.height / limits.height)
            }
    }

    private func setZoom(_ value: Double) {
        zoom = min(Self.maxZoom, max(Self.minZoom, value))
        crownFocused = true
    }
}

enum AttachmentViewport {
    static func fit(_ image: CGSize, in viewport: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return .zero }
        let ratio = min(viewport.width / image.width, viewport.height / image.height)
        return CGSize(width: image.width * ratio, height: image.height * ratio)
    }

    static func fillZoom(for fitted: CGSize, in viewport: CGSize) -> Double {
        guard fitted.width > 0, fitted.height > 0 else { return 1 }
        return max(viewport.width / fitted.width, viewport.height / fitted.height)
    }

    static func limits(for fitted: CGSize, in viewport: CGSize, zoom: Double) -> CGSize {
        CGSize(width: max(0, (fitted.width * zoom - viewport.width) / 2),
               height: max(0, (fitted.height * zoom - viewport.height) / 2))
    }

    static func offset(center: CGSize, translation: CGSize, limits: CGSize) -> CGSize {
        CGSize(width: min(limits.width, max(-limits.width, center.width * limits.width + translation.width)),
               height: min(limits.height, max(-limits.height, center.height * limits.height + translation.height)))
    }
}
