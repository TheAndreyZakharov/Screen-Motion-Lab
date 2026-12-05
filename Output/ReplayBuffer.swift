import AVFoundation

final class ReplayAudioRoute: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: RecordingOutput?

    func setWriter(_ writer: RecordingOutput?) {
        lock.withLock { self.writer = writer }
    }

    func append(_ sample: CMSampleBuffer, source: RecordingAudioSource) {
        lock.withLock { writer?.appendAudio(sample, source: source) }
    }
}

@MainActor
final class ReplayBuffer: ObservableObject {
    private struct Format: Equatable {
        let width: Int
        let height: Int
        let fps: Int
        let codec: OutputVideoCodec
        let color: OutputColorSpace
        let systemAudio: Bool
        let microphone: Bool
        let microphoneID: String?

        init(_ scene: SceneConfiguration) {
            width = scene.outputWidth
            height = scene.outputHeight
            fps = scene.outputFramesPerSecond
            codec = scene.outputCodec
            color = scene.activeOutputColorSpace
            systemAudio = scene.capturesSystemAudio
            microphone = scene.capturesMicrophone
            microphoneID = scene.microphoneDeviceID
        }
    }

    // Export snapshots retain their files while the rolling buffer continues pruning.
    private final class File: @unchecked Sendable {
        let url: URL
        private let directory: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ScreenMotionLab-Replay-\(UUID().uuidString)", isDirectory: true)
            url = directory.appendingPathComponent("segment.mp4")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private struct Segment {
        let file: File
        let duration: Double
    }

    @Published private(set) var bufferedSeconds = 0
    @Published private(set) var isSaving = false
    @Published private(set) var savedURL: URL?
    @Published private(set) var errorMessage: String?
    @Published var isEnabled = UserDefaults.standard.bool(forKey: "screenMotionLab.replayEnabled") {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "screenMotionLab.replayEnabled")
            reconcile()
        }
    }
    @Published var minutes = max(1, min(15, UserDefaults.standard.object(forKey: "screenMotionLab.replayMinutes") as? Int ?? 5)) {
        didSet {
            UserDefaults.standard.set(minutes, forKey: "screenMotionLab.replayMinutes")
            prune()
        }
    }

    let audio = ReplayAudioRoute()
    private let frames: CapturedFrameBuffer
    private var scene: SceneConfiguration?
    private var format: Format?
    private var live = false
    private var segments: [Segment] = []
    private var writer: RecordingOutput?
    private var file: File?
    private var ticker: Task<Void, Never>?
    private var finishing: Task<Void, Never>?
    private var generation = 0
    private var shuttingDown = false

    init(frames: CapturedFrameBuffer) {
        self.frames = frames
    }

    func update(live: Bool, scene: SceneConfiguration) {
        self.live = live
        self.scene = scene
        reconcile()
    }

    private func reconcile() {
        guard isEnabled, !shuttingDown, let scene else {
            if format != nil || writer != nil || !segments.isEmpty { reset() }
            return
        }
        let newFormat = Format(scene)
        if format != newFormat {
            reset()
            guard writer == nil, finishing == nil else { return }
            format = newFormat
        }
        if live {
            guard ticker == nil, finishing == nil, writer == nil else { return }
            startSegment()
            scheduleRotation()
        } else {
            ticker?.cancel()
            ticker = nil
            finishSegment()
        }
    }

    func shutdown() async {
        shuttingDown = true
        reset()
        await finishing?.value
        // A rotation can have a second writer ready while the first one finishes.
        await finishing?.value
    }

    private func reset() {
        generation += 1
        ticker?.cancel()
        ticker = nil
        audio.setWriter(nil)
        finishSegment()
        segments.removeAll()
        bufferedSeconds = 0
        format = nil
        errorMessage = nil
    }

    private func startSegment() {
        guard live, isEnabled, !shuttingDown, let scene, frames.latest.pixelBuffer != nil else { return }
        do {
            let file = try File()
            let recorder = RecordingOutput(frameBuffer: frames)
            try recorder.start(url: file.url, scene: scene)
            self.file = file
            writer = recorder
            audio.setWriter(recorder)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleRotation() {
        guard live, isEnabled, ticker == nil else { return }
        ticker = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            self.ticker = nil
            self.finishSegment(continueCapture: true)
            self.scheduleRotation()
        }
    }

    private func finishSegment(continueCapture: Bool = false) {
        guard finishing == nil else { return }
        guard let writer, let file else {
            if continueCapture { startSegment() }
            return
        }
        audio.setWriter(nil)
        self.writer = nil
        self.file = nil
        let currentGeneration = generation
        finishing = Task { [weak self] in
            let result: Result<Double, Error>
            do {
                _ = try await writer.stop()
                let duration = try await AVURLAsset(url: file.url).load(.duration)
                result = .success(duration.seconds)
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.finishing = nil
            if self.generation == currentGeneration {
                switch result {
                case .success(let duration) where duration.isFinite && duration > 0:
                    self.segments.append(Segment(file: file, duration: duration))
                    self.errorMessage = nil
                    self.prune()
                case .failure(RecordingError.noFramesRecorded): break
                case .failure(let error): self.errorMessage = error.localizedDescription
                default: break
                }
            }
            self.reconcile()
        }
        if continueCapture, live, isEnabled { startSegment() }
    }

    private func prune() {
        var total = segments.reduce(0) { $0 + $1.duration }
        while segments.count > 1, total - segments[0].duration >= Double(minutes * 60) {
            total -= segments.removeFirst().duration
        }
        bufferedSeconds = min(minutes * 60, Int(total))
    }

    func save() async {
        guard isEnabled, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        let currentGeneration = generation
        await finishing?.value
        guard currentGeneration == generation else { return }
        finishSegment(continueCapture: true)
        await finishing?.value
        guard currentGeneration == generation else { return }
        let snapshot = segments.map(\.file)
        defer { withExtendedLifetime(snapshot) {} }
        guard !snapshot.isEmpty else {
            errorMessage = "The replay buffer has no video yet."
            return
        }
        do {
            let directory = try FileManager.default.url(for: .moviesDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
                .appendingPathComponent("Screen Motion Lab Clips", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let timestamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)
                .dateSeparator(.dash).timeSeparator(.omitted))
            let destination = directory.appendingPathComponent("Replay \(timestamp)-\(UUID().uuidString.prefix(6)).mp4")
            try await Self.export(snapshot.map(\.url), seconds: minutes * 60, to: destination)
            savedURL = destination
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    nonisolated static func export(_ urls: [URL], seconds: Int, to destination: URL) async throws {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var audioTracks: [AVMutableCompositionTrack] = []
        var cursor = CMTime.zero
        for url in urls {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let range = try await source.load(.timeRange)
            guard range.isValid, range.duration > .zero else { continue }
            let destinationEnd = cursor + range.duration
            try video.insertTimeRange(range, of: source, at: cursor)
            for (index, audio) in try await asset.loadTracks(withMediaType: .audio)
                .sorted(by: { $0.trackID < $1.trackID }).enumerated() {
                if index == audioTracks.count {
                    guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    audioTracks.append(track)
                }
                let available = range.intersection(try await audio.load(.timeRange))
                guard available.isValid, available.duration > .zero else { continue }
                let target = cursor + (available.start - range.start)
                let track = audioTracks[index]
                if target > track.timeRange.end {
                    track.insertEmptyTimeRange(CMTimeRange(start: track.timeRange.end, end: target))
                }
                try track.insertTimeRange(available, of: audio, at: target)
            }
            cursor = destinationEnd
        }
        guard cursor > .zero,
              let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RecordingError.noFramesRecorded
        }
        let duration = min(cursor, CMTime(seconds: Double(seconds), preferredTimescale: 600))
        exporter.timeRange = CMTimeRange(start: cursor - duration, duration: duration)
        do {
            try await exporter.export(to: destination, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}
