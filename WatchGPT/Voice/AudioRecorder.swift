import AVFoundation
import Observation

enum AudioSessionQueue {
    private static let queue = DispatchQueue(label: "watchgpt.audio-session", qos: .userInitiated)

    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    static func async(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }

    static func deactivate() {
        queue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

private final class RecorderBox: @unchecked Sendable {
    let recorder: AVAudioRecorder
    init(_ recorder: AVAudioRecorder) { self.recorder = recorder }
}

@MainActor
@Observable
final class AudioRecorder {
    enum RecorderError: LocalizedError {
        case permissionDenied
        case couldNotStart

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return String(localized: "Нет доступа к микрофону. Разрешите его в настройках часов: Конфиденциальность → Микрофон.")
            case .couldNotStart: return String(localized: "Не удалось включить микрофон.")
            }
        }
    }

    @ObservationIgnored private(set) var level: Double = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var heardSpeech = false

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var recordedBeforeResume: TimeInterval = 0
    @ObservationIgnored private var resumedAt = Date.now
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private(set) var isWhisper = false
    @ObservationIgnored private var recentLevels: [Float] = []
    @ObservationIgnored private var isResuming = false
    @ObservationIgnored private var startGeneration = 0

    var isActive: Bool { isRecording || isPaused }

    func start(whisper: Bool = false) async throws {
        guard await Self.requestPermission() else { throw RecorderError.permissionDenied }
        try Task.checkCancellation()
        stopMetering()
        startGeneration += 1
        let generation = startGeneration
        let previous = recorder.map(RecorderBox.init)
        recorder = nil
        isWhisper = whisper
        let url = FileManager.default.temporaryDirectory
            .appending(path: "dictation-\(UUID()).\(whisper ? "wav" : "m4a")")
        let box = try await AudioSessionQueue.run {
            previous?.recorder.stop()
            previous?.recorder.deleteRecording()
            return try Self.makeRecorder(url: url, whisper: whisper)
        }
        let superseded = generation != startGeneration
        if Task.isCancelled || superseded {
            AudioSessionQueue.async {
                box.recorder.stop()
                box.recorder.deleteRecording()
            }
            if !superseded { AudioSessionQueue.deactivate() }
            throw CancellationError()
        }
        recorder = box.recorder

        resetLevels()
        elapsed = 0
        recordedBeforeResume = 0
        resumedAt = .now
        heardSpeech = false
        isPaused = false
        isRecording = true
        observeInterruptions()
        startMetering()
    }

    nonisolated private static func makeRecorder(url: URL, whisper: Bool) throws -> RecorderBox {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: whisper ? .measurement : .default, options: [])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: settings(whisper: whisper))
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw RecorderError.couldNotStart }
            return RecorderBox(recorder)
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    nonisolated private static func settings(whisper: Bool) -> [String: Any] {
        whisper ? [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ] : [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
    }

    private func resetLevels() {
        recentLevels = []
        level = 0
    }

    func pause() {
        guard let recorder, isRecording else { return }
        recorder.pause()
        markPaused()
    }

    func resume() async throws {
        guard let recorder, isPaused, !isResuming else { return }
        isResuming = true
        defer { isResuming = false }
        let box = RecorderBox(recorder)
        try await AudioSessionQueue.run {
            try AVAudioSession.sharedInstance().setActive(true)
            guard box.recorder.record() else { throw RecorderError.couldNotStart }
        }
        guard self.recorder === recorder, isPaused else { return }
        resumedAt = .now
        isPaused = false
        isRecording = true
        startMetering()
    }

    func stop() async -> URL? {
        guard let recorder else { return nil }
        let duration = currentDuration
        let url = recorder.url
        let box = RecorderBox(recorder)
        self.recorder = nil
        resetState()
        _ = try? await AudioSessionQueue.run {
            box.recorder.stop()
            if duration <= 0.3 { box.recorder.deleteRecording() }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        return duration > 0.3 ? url : nil
    }

    func cancel() {
        if let box = recorder.map(RecorderBox.init) {
            AudioSessionQueue.async {
                box.recorder.stop()
                box.recorder.deleteRecording()
            }
        }
        recorder = nil
        finish()
    }

    private var currentDuration: TimeInterval {
        isRecording ? recordedBeforeResume + Date.now.timeIntervalSince(resumedAt) : recordedBeforeResume
    }

    private func markPaused() {
        guard isRecording else { return }
        recordedBeforeResume += Date.now.timeIntervalSince(resumedAt)
        elapsed = recordedBeforeResume
        isRecording = false
        isPaused = true
        stopMetering()
        resetLevels()
    }

    private func finish() {
        resetState()
        AudioSessionQueue.deactivate()
    }

    private func resetState() {
        isRecording = false
        isPaused = false
        stopMetering()
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
    }

    private func observeInterruptions() {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
            MainActor.assumeIsolated { self?.markPaused() }
        }
    }

    private func startMetering() {
        stopMetering()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func stopMetering() {
        meterTask?.cancel()
        meterTask = nil
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        guard recorder.isRecording else {
            markPaused()
            return
        }
        recorder.updateMeters()
        let db = recorder.averagePower(forChannel: 0)
        let floor: Float = isWhisper ? -64 : -52
        let range: Float = isWhisper ? 40 : 46
        recentLevels.append(max(0, min(1, (db - floor) / range)))
        if recentLevels.count > 3 { recentLevels.removeFirst(recentLevels.count - 3) }
        level = Double(recentLevels.reduce(0, +)) / Double(recentLevels.count)
        let seconds = currentDuration.rounded(.down)
        if seconds != elapsed { elapsed = seconds }
        if db > (isWhisper ? -48 : -36), !heardSpeech { heardSpeech = true }
    }

    private static func requestPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            }
        }
    }
}

enum AudioBoost {
    private static let cutoff: Double = 90
    private static let bitRate = 64_000
    private static let maxLosslessBytes: AVAudioFramePosition = 20_000_000

    static func needsBoost(_ url: URL) -> Bool {
        url.pathExtension == "wav" && !url.deletingPathExtension().lastPathComponent.hasSuffix("-boosted")
    }

    static func prepare(_ url: URL) async -> URL {
        await Task.detached(priority: .userInitiated) {
            (try? process(url)) ?? url
        }.value
    }

    private static func process(_ input: URL) throws -> URL {
        let source = try AVAudioFile(forReading: input)
        let format = source.processingFormat
        let window = max(1, Int(format.sampleRate * 0.02))
        let chunk = AVAudioFrameCount(window * 16)
        guard format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let gains = try windowGains(source, buffer: buffer, window: window)
        let lossless = source.length * 2 <= maxLosslessBytes
        let name = input.deletingPathExtension().lastPathComponent + "-boosted"
        let output = input.deletingLastPathComponent().appending(path: name)
            .appendingPathExtension(lossless ? "wav" : "m4a")
        do {
            try encode(source, buffer: buffer, gains: gains, window: window, lossless: lossless, to: output)
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    private static func windowGains(_ source: AVAudioFile, buffer: AVAudioPCMBuffer, window: Int) throws -> [Float] {
        var filter = HighPass(sampleRate: source.processingFormat.sampleRate, cutoff: cutoff)
        var levels: [Float] = []
        while source.framePosition < source.length {
            try source.read(into: buffer, frameCount: buffer.frameCapacity)
            let count = Int(buffer.frameLength)
            guard count > 0, let samples = buffer.floatChannelData?[0] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for start in stride(from: 0, to: count, by: window) {
                let end = min(start + window, count)
                var energy: Float = 0
                for i in start..<end {
                    let sample = filter.process(samples[i])
                    energy += sample * sample
                }
                levels.append(10 * log10(max(energy / Float(end - start), 1e-10)))
            }
        }
        guard !levels.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let sorted = levels.sorted()
        let floorDB = sorted[(sorted.count - 1) / 10]
        let gainDB = levels.map { level in
            let contrast = max(0, min(1, (level - floorDB - 2) / 12))
            let desired = max(0, min(42, (-20 - level) * 0.9))
            let background = min(desired, 8)
            return background + contrast * (desired - background)
        }

        return (0...gainDB.count).map { index in
            let left = gainDB[max(0, index - 1)]
            let right = gainDB[min(index, gainDB.count - 1)]
            return pow(10, (left + right) / 40)
        }
    }

    private static func encode(_ source: AVAudioFile, buffer: AVAudioPCMBuffer, gains: [Float], window: Int, lossless: Bool, to url: URL) throws {
        source.framePosition = 0
        var filter = HighPass(sampleRate: source.processingFormat.sampleRate, cutoff: cutoff)
        let settings: [String: Any] = lossless ? [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: source.processingFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ] : [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: source.processingFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitRate,
        ]
        let output = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: source.processingFormat.commonFormat,
            interleaved: source.processingFormat.isInterleaved
        )
        while source.framePosition < source.length {
            let firstWindow = Int(source.framePosition) / window
            try source.read(into: buffer, frameCount: buffer.frameCapacity)
            let count = Int(buffer.frameLength)
            guard count > 0, let samples = buffer.floatChannelData?[0] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for start in stride(from: 0, to: count, by: window) {
                let index = firstWindow + start / window
                let end = min(start + window, count)
                var gain = gains[index]
                let step = (gains[index + 1] - gain) / Float(end - start)
                for i in start..<end {
                    samples[i] = limit(filter.process(samples[i]) * gain)
                    gain += step
                }
            }
            try output.write(from: buffer)
        }
    }

    private static func limit(_ x: Float) -> Float {
        let knee: Float = 0.8
        let magnitude = abs(x)
        guard magnitude > knee else { return x }
        let shaped = knee + (1 - knee) * tanh((magnitude - knee) / (1 - knee))
        return x < 0 ? -shaped : shaped
    }

    private struct HighPass {
        private let b0, b1, b2, a1, a2: Float
        private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

        init(sampleRate: Double, cutoff: Double) {
            let w = 2 * Double.pi * cutoff / sampleRate
            let alpha = sin(w) / (2 * 0.7071)
            let cosw = cos(w)
            let a0 = 1 + alpha
            b0 = Float((1 + cosw) / 2 / a0)
            b1 = Float(-(1 + cosw) / a0)
            b2 = b0
            a1 = Float(-2 * cosw / a0)
            a2 = Float((1 - alpha) / a0)
        }

        mutating func process(_ x: Float) -> Float {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            return y
        }
    }
}

@MainActor
@Observable
final class RecordingPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?

    @ObservationIgnored private var startToken: UUID?

    func toggle(_ url: URL) {
        if isPlaying {
            stop()
            return
        }
        let token = UUID()
        startToken = token
        isPlaying = true
        Task {
            try? await AudioSessionQueue.run {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .default, options: [])
                try? session.setActive(true)
            }
            guard startToken == token, isPlaying else { return }
            guard let player = try? AVAudioPlayer(contentsOf: url) else {
                finished()
                return
            }
            player.delegate = self
            guard player.play() else {
                finished()
                return
            }
            self.player = player
        }
    }

    func stop() {
        guard isPlaying else { return }
        player?.stop()
        finished()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finished() }
    }

    private func finished() {
        startToken = nil
        player = nil
        isPlaying = false
        AudioSessionQueue.deactivate()
    }
}
