import SwiftUI
import UIKit

enum AttachmentSource: Hashable {
    case local(String)
    case remote(RemoteImage, conversationID: String)
}

struct AttachmentGallery: View {
    private let sources: [AttachmentSource]
    @State private var selected: AttachmentSource?
    @State private var showsBack = true
    @State private var zoomed = false

    init(source: AttachmentSource, gallery: [AttachmentSource]) {
        var seen: Set<AttachmentSource> = []
        sources = (gallery.contains(source) ? gallery : [source]).filter { seen.insert($0).inserted }
        _selected = State(initialValue: source)
    }

    var body: some View {
        Group {
            if sources.count == 1, let source = sources.first {
                page(source)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(sources, id: \.self) { source in
                            page(source)
                                .containerRelativeFrame(.horizontal)
                                .id(source)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $selected)
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollDisabled(zoomed)
            }
        }
        .onChange(of: selected) { _, _ in
            zoomed = false
            showsBack = true
        }
        .ignoresSafeArea()
        .background { Color.black.ignoresSafeArea() }
        .toolbar(showsBack ? .visible : .hidden, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .bottomBar)
        .persistentSystemOverlays(.hidden)
    }

    private func page(_ source: AttachmentSource) -> some View {
        AttachmentViewer(source: source, active: selected == source, showsBack: $showsBack, zoomed: $zoomed)
    }
}

private struct AttachmentViewer: View {
    @Environment(ChatStore.self) private var store
    let source: AttachmentSource
    let active: Bool
    @Binding var showsBack: Bool
    @Binding var zoomed: Bool
    @State private var picture: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let picture {
                AttachmentCanvas(picture: picture, active: active, showsBack: $showsBack, zoomed: $zoomed)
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    let active: Bool
    @Binding var showsBack: Bool
    @Binding var zoomed: Bool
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
                .simultaneousGesture(pan(limits: limits), including: zoom > Self.minZoom ? .all : .subviews)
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
        .onChange(of: active, initial: true) { _, visible in
            crownFocused = visible
            if !visible { setZoomToFit() }
        }
        .onChange(of: zoom) { old, value in
            if value <= Self.minZoom { center = .zero }
            if active, (old <= Self.minZoom) != (value <= Self.minZoom) {
                zoomed = value > Self.minZoom
                showsBack = !zoomed
            }
        }
    }

    private func setZoomToFit() {
        zoom = Self.minZoom
        center = .zero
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
