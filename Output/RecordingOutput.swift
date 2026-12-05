import AVFoundation
import AudioToolbox
import CoreVideo
import Darwin
import Foundation
import VideoToolbox

enum RecordingState: Equatable {
    case idle
    case preparing
    case recording
    case finishing
    case failed(String)

    var title: String {
        switch self {
        case .idle: "Ready to record"
        case .preparing: "Preparing recording"
        case .recording: "Recording"
        case .finishing: "Finishing file"
        case .failed(let message): message
        }
    }
}

enum RecordingAudioSource: Hashable {
    case system
    case microphone
}

// Mutable writer state is confined to `queue`; the callback is installed once during AppModel setup.
final class RecordingOutput: @unchecked Sendable {
    private static let maximumPendingAudioSamples = 100
    private struct AudioIngress {
        let sessionID: UUID
        let sources: Set<RecordingAudioSource>
        var queuedSamples = 0
        var overflowed = false
    }
    private let frameBuffer: CapturedFrameBuffer
    private let queue = DispatchQueue(label: "com.screenmotionlab.recording", qos: .userInitiated)
    private let audioIngressLock = NSLock()
    private var audioIngress: AudioIngress?
    private var audioSessionID: UUID?
    private var frameTimer: DispatchSourceTimer?
    private var blackPixelBuffer: CVPixelBuffer?
    private var outputFrameRate = 30
    private var observerID: UUID?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var microphoneAudioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var outputURL: URL?
    private var workingURL: URL?
    private var sessionStarted = false
    private var lastPresentationTime = CMTime.invalid
    private var pendingSystemAudioSamples: [CMSampleBuffer] = []
    private var pendingMicrophoneSamples: [CMSampleBuffer] = []
    private var stopContinuations: [CheckedContinuation<URL, Error>] = []
    private var status: RecordingState = .idle

    var onStateChange: ((RecordingState) -> Void)?

    init(frameBuffer: CapturedFrameBuffer) {
        self.frameBuffer = frameBuffer
        observerID = frameBuffer.addFrameObserver { [weak self] snapshot in
            if snapshot.pixelBuffer == nil { self?.enqueuePrivacyFrame() }
        }
    }

    deinit {
        frameTimer?.cancel()
        if let observerID { frameBuffer.removeFrameObserver(observerID) }
    }

    func start(url: URL, scene: SceneConfiguration) throws {
        try queue.sync {
            guard status != .preparing, status != .recording, status != .finishing else {
                throw RecordingError.alreadyRecording
            }
            guard scene.outputWidth > 0, scene.outputHeight > 0 else {
                throw RecordingError.invalidDimensions
            }

            guard !scene.activeOutputColorSpace.isHDR || scene.outputCodec == .hevc else {
                throw RecordingError.hdrRequiresHEVC
            }
            let workingURL = url.deletingLastPathComponent()
                .appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).partial.mp4")
            let writer = try AVAssetWriter(outputURL: workingURL, fileType: .mp4)
            var setupCompleted = false
            defer {
                if !setupCompleted { try? FileManager.default.removeItem(at: workingURL) }
            }
            let codecType: AVVideoCodecType = scene.outputCodec == .hevc ? .hevc : .h264
            let pixelsPerSecond = Double(scene.outputWidth * scene.outputHeight * scene.outputFramesPerSecond)
            let compression: [String: Any] = [
                AVVideoAverageBitRateKey: Int(pixelsPerSecond * (scene.outputCodec == .hevc ? 0.075 : 0.10)),
                AVVideoExpectedSourceFrameRateKey: scene.outputFramesPerSecond,
                AVVideoMaxKeyFrameIntervalKey: scene.outputFramesPerSecond * 2,
                AVVideoAllowFrameReorderingKey: false
            ]
            var settings: [String: Any] = [
                AVVideoCodecKey: codecType,
                AVVideoWidthKey: scene.outputWidth,
                AVVideoHeightKey: scene.outputHeight,
                AVVideoCompressionPropertiesKey: compression
            ]
            if scene.activeOutputColorSpace.requiresWideGamut {
                if scene.activeOutputColorSpace.isHDR {
                    settings[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
                }
                settings[AVVideoColorPropertiesKey] = [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65,
                    AVVideoTransferFunctionKey: scene.activeOutputColorSpace.isHDR
                        ? AVVideoTransferFunction_SMPTE_ST_2084_PQ
                        : AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
                ]
            } else {
                settings[AVVideoColorPropertiesKey] = [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
                ]
            }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecordingError.cannotAddVideoInput }
            writer.add(input)

            var systemAudioInput: AVAssetWriterInput?
            var microphoneAudioInput: AVAssetWriterInput?
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            if scene.capturesSystemAudio {
                let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                candidate.expectsMediaDataInRealTime = true
                guard writer.canAdd(candidate) else { throw RecordingError.cannotAddAudioInput }
                writer.add(candidate)
                systemAudioInput = candidate
            }
            if scene.capturesMicrophone {
                let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                candidate.expectsMediaDataInRealTime = true
                guard writer.canAdd(candidate) else { throw RecordingError.cannotAddAudioInput }
                writer.add(candidate)
                microphoneAudioInput = candidate
            }

            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: scene.activeOutputColorSpace.isHDR
                        ? kCVPixelFormatType_64RGBAHalf
                        : kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: scene.outputWidth,
                    kCVPixelBufferHeightKey as String: scene.outputHeight,
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ]
            )
            let blackPixelBuffer = try Self.makeBlackPixelBuffer(
                width: scene.outputWidth,
                height: scene.outputHeight,
                isHDR: scene.activeOutputColorSpace.isHDR
            )
            self.writer = writer
            self.input = input
            self.systemAudioInput = systemAudioInput
            self.microphoneAudioInput = microphoneAudioInput
            self.adaptor = adaptor
            self.blackPixelBuffer = blackPixelBuffer
            self.outputURL = url
            self.workingURL = workingURL
            self.outputFrameRate = scene.outputFramesPerSecond
            self.sessionStarted = false
            self.lastPresentationTime = .invalid
            self.pendingSystemAudioSamples.removeAll(keepingCapacity: true)
            self.pendingMicrophoneSamples.removeAll(keepingCapacity: true)
            var sources: Set<RecordingAudioSource> = []
            if systemAudioInput != nil { sources.insert(.system) }
            if microphoneAudioInput != nil { sources.insert(.microphone) }
            if !sources.isEmpty {
                let sessionID = UUID()
                audioSessionID = sessionID
                audioIngressLock.withLock { audioIngress = AudioIngress(sessionID: sessionID, sources: sources) }
            }
            setStatus(.preparing)
            startFrameTimer()
            setupCompleted = true
        }
    }

    func stop() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let writer = self.writer, let input = self.input,
                      let outputURL = self.outputURL, let workingURL = self.workingURL else {
                    continuation.resume(throwing: RecordingError.notRecording)
                    return
                }
                if self.status == .finishing {
                    self.stopContinuations.append(continuation)
                    return
                }
                self.stopContinuations.append(continuation)
                self.audioIngressLock.withLock { self.audioIngress = nil }
                self.frameTimer?.cancel()
                self.frameTimer = nil
                guard self.sessionStarted, self.lastPresentationTime.isValid else {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: workingURL)
                    self.reset()
                    self.completeStop(.failure(RecordingError.noFramesRecorded))
                    return
                }

                guard self.flushPendingAudio(after: self.writerSessionStart) else {
                    return
                }
                guard self.pendingSystemAudioSamples.isEmpty,
                      self.pendingMicrophoneSamples.isEmpty else {
                    self.fail(writer, fallback: RecordingError.audioBackpressureExceeded)
                    return
                }

                self.setStatus(.finishing)
                input.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.microphoneAudioInput?.markAsFinished()
                writer.finishWriting {
                    self.queue.async {
                        guard writer.status == .completed else {
                            let reason = writer.error?.localizedDescription ?? "The asset writer did not complete."
                            writer.cancelWriting()
                            let partialURL = self.preserveWorkingRecording(label: "Incomplete")
                            if partialURL == nil {
                                try? FileManager.default.removeItem(at: workingURL)
                            }
                            let error = RecordingError.finishFailed(
                                reason: reason,
                                partialPath: partialURL?.path
                            )
                            self.reset()
                            self.completeStop(.failure(error))
                            return
                        }
                        let renameStatus = workingURL.path.withCString { sourcePath in
                            outputURL.path.withCString { destinationPath in
                                Darwin.rename(sourcePath, destinationPath)
                            }
                        }
                        guard renameStatus == 0 else {
                            let commitErrno = errno
                            let error = RecordingError.commitFailed(
                                partialPath: self.preserveWorkingRecording(label: "Recovered")?.path ?? workingURL.path,
                                reason: String(cString: strerror(commitErrno))
                            )
                            self.reset()
                            self.completeStop(.failure(error))
                            return
                        }
                        self.reset()
                        self.completeStop(.success(outputURL))
                    }
                }
            }
        }
    }

    private func enqueuePrivacyFrame() {
        queue.async { [weak self] in
            self?.appendLatestFrame()
        }
    }

    private func startFrameTimer() {
        frameTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now(),
            repeating: .nanoseconds(1_000_000_000 / max(outputFrameRate, 1)),
            leeway: .milliseconds(1)
        )
        timer.setEventHandler { [weak self] in
            self?.appendLatestFrame()
        }
        frameTimer = timer
        timer.resume()
    }

    private func appendLatestFrame() {
        guard let writer,
              let input,
              let adaptor,
              let pixelBuffer = frameBuffer.latest.pixelBuffer ?? blackPixelBuffer,
              status == .preparing || status == .recording else { return }

        let timestamp = CMClockGetTime(CMClockGetHostTimeClock())
        guard timestamp.isValid, timestamp.isNumeric else { return }
        if !sessionStarted {
            guard writer.startWriting() else {
                fail(writer, fallback: RecordingError.startFailed)
                return
            }
            let pendingAudio = pendingSystemAudioSamples + pendingMicrophoneSamples
            let firstAudioTime = pendingAudio
                .min { CMTimeCompare(CMSampleBufferGetPresentationTimeStamp($0), CMSampleBufferGetPresentationTimeStamp($1)) < 0 }
                .map(CMSampleBufferGetPresentationTimeStamp)
            let sessionStart = firstAudioTime.flatMap { $0.isValid && $0.isNumeric ? $0 : nil }
                .map { CMTimeCompare($0, timestamp) < 0 ? $0 : timestamp } ?? timestamp
            writer.startSession(atSourceTime: sessionStart)
            sessionStarted = true
            setStatus(.recording)
            guard flushPendingAudio(after: sessionStart) else { return }
        } else {
            guard flushPendingAudio(after: writerSessionStart) else { return }
        }

        if lastPresentationTime.isValid && CMTimeCompare(timestamp, lastPresentationTime) <= 0 { return }
        guard input.isReadyForMoreMediaData else { return }
        guard adaptor.append(pixelBuffer, withPresentationTime: timestamp) else {
            fail(writer, fallback: RecordingError.appendFailed)
            return
        }
        lastPresentationTime = timestamp
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, source: RecordingAudioSource) {
        let admission: (sessionID: UUID, overflow: Bool)? = audioIngressLock.withLock {
            guard let ingress = audioIngress, ingress.sources.contains(source), !ingress.overflowed else { return nil }
            if ingress.queuedSamples >= Self.maximumPendingAudioSamples * 2 {
                audioIngress?.overflowed = true
                return (ingress.sessionID, true)
            }
            audioIngress?.queuedSamples += 1
            return (ingress.sessionID, false)
        }
        guard let admission else { return }
        queue.async { [weak self] in
            guard let self else { return }
            defer {
                if !admission.overflow {
                    self.audioIngressLock.withLock {
                        if self.audioIngress?.sessionID == admission.sessionID { self.audioIngress?.queuedSamples -= 1 }
                    }
                }
            }
            guard self.audioSessionID == admission.sessionID, let writer = self.writer,
                  self.status == .preparing || self.status == .recording else { return }
            if admission.overflow {
                self.fail(writer, fallback: RecordingError.audioBackpressureExceeded)
                return
            }
            guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard timestamp.isValid, timestamp.isNumeric else { return }
            guard writer.status == .writing || writer.status == .unknown else {
                self.fail(writer, fallback: writer.error ?? RecordingError.appendFailed)
                return
            }

            if source == .system {
                self.pendingSystemAudioSamples.append(sampleBuffer)
                guard self.pendingSystemAudioSamples.count <= Self.maximumPendingAudioSamples else {
                    self.fail(writer, fallback: RecordingError.audioBackpressureExceeded)
                    return
                }
            } else {
                self.pendingMicrophoneSamples.append(sampleBuffer)
                guard self.pendingMicrophoneSamples.count <= Self.maximumPendingAudioSamples else {
                    self.fail(writer, fallback: RecordingError.audioBackpressureExceeded)
                    return
                }
            }

            if self.sessionStarted {
                _ = self.flushPendingAudio(after: self.writerSessionStart)
            }
        }
    }

    private var writerSessionStart = CMTime.invalid

    private func flushPendingAudio(after sessionStart: CMTime) -> Bool {
        writerSessionStart = sessionStart
        guard let writer else {
            pendingSystemAudioSamples.removeAll(keepingCapacity: true)
            pendingMicrophoneSamples.removeAll(keepingCapacity: true)
            return false
        }
        guard writer.status == .writing else {
            fail(writer, fallback: writer.error ?? RecordingError.appendFailed)
            return false
        }
        guard let pendingSystemAudioSamples = appendPendingAudio(
            pendingSystemAudioSamples,
            to: systemAudioInput,
            after: sessionStart
        ) else { return false }
        self.pendingSystemAudioSamples = pendingSystemAudioSamples
        guard let pendingMicrophoneSamples = appendPendingAudio(
            pendingMicrophoneSamples,
            to: microphoneAudioInput,
            after: sessionStart
        ) else { return false }
        self.pendingMicrophoneSamples = pendingMicrophoneSamples
        return true
    }

    private func appendPendingAudio(
        _ samples: [CMSampleBuffer],
        to input: AVAssetWriterInput?,
        after sessionStart: CMTime
    ) -> [CMSampleBuffer]? {
        guard let input else { return [] }
        guard let writer else { return nil }
        guard writer.status == .writing else {
            fail(writer, fallback: writer.error ?? RecordingError.appendFailed)
            return nil
        }
        var consumedCount = 0
        for sampleBuffer in samples {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard CMTimeCompare(timestamp, sessionStart) >= 0 else {
                consumedCount += 1
                continue
            }
            guard input.isReadyForMoreMediaData else { break }
            guard input.append(sampleBuffer) else {
                fail(writer, fallback: RecordingError.appendFailed)
                return nil
            }
            consumedCount += 1
        }
        return consumedCount == 0 ? samples : Array(samples.dropFirst(consumedCount))
    }

    private func fail(_ writer: AVAssetWriter, fallback: Error) {
        let writerStatus = writer.status
        let reason = writer.error?.localizedDescription ?? fallback.localizedDescription
        // cancelWriting() deletes the writer's output URL, so move the recoverable file first.
        let partialURL = preserveWorkingRecording(label: "Incomplete")
        if writerStatus == .unknown || writerStatus == .writing {
            writer.cancelWriting()
        }
        let partialPath = partialURL.flatMap { url in
            FileManager.default.fileExists(atPath: url.path) ? url.path : nil
        }
        if partialPath == nil, let workingURL {
            try? FileManager.default.removeItem(at: workingURL)
        }
        let message = RecordingError.writeFailed(reason: reason, partialPath: partialPath).localizedDescription
        setStatus(.failed(message))
        reset(keepFailure: true)
        completeStop(.failure(RecordingError.writeFailed(reason: reason, partialPath: partialPath)))
    }

    private func completeStop(_ result: Result<URL, Error>) {
        let continuations = stopContinuations
        stopContinuations.removeAll(keepingCapacity: true)
        for continuation in continuations {
            continuation.resume(with: result)
        }
    }

    private func preserveWorkingRecording(label: String) -> URL? {
        guard let workingURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: workingURL.path) else { return nil }
        let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard fileSize > 0 else { return nil }
        let baseName = outputURL?.deletingPathExtension().lastPathComponent ?? "Screen Motion Lab Recording"
        let partialURL = workingURL.deletingLastPathComponent()
            .appendingPathComponent("\(baseName)-\(label)-\(UUID().uuidString).mp4")
        do {
            try FileManager.default.moveItem(at: workingURL, to: partialURL)
            return partialURL
        } catch {
            return workingURL
        }
    }

    private static func makeBlackPixelBuffer(width: Int, height: Int, isHDR: Bool) throws -> CVPixelBuffer {
        let pixelFormat = isHDR ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            attributes as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer,
              CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else {
            throw RecordingError.cannotCreateBlackFrame
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw RecordingError.cannotCreateBlackFrame
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        memset(baseAddress, 0, bytesPerRow * height)
        return pixelBuffer
    }

    private func setStatus(_ newStatus: RecordingState) {
        status = newStatus
        onStateChange?(newStatus)
    }

    private func reset(keepFailure: Bool = false) {
        audioIngressLock.withLock { audioIngress = nil }
        audioSessionID = nil
        frameTimer?.cancel()
        frameTimer = nil
        writer = nil
        input = nil
        systemAudioInput = nil
        microphoneAudioInput = nil
        adaptor = nil
        blackPixelBuffer = nil
        outputFrameRate = 30
        outputURL = nil
        workingURL = nil
        sessionStarted = false
        lastPresentationTime = .invalid
        writerSessionStart = .invalid
        pendingSystemAudioSamples.removeAll(keepingCapacity: true)
        pendingMicrophoneSamples.removeAll(keepingCapacity: true)
        if !keepFailure { setStatus(.idle) }
    }
}

enum RecordingError: LocalizedError {
    case alreadyRecording
    case invalidDimensions
    case cannotAddVideoInput
    case cannotAddAudioInput
    case cannotCreateBlackFrame
    case startFailed
    case appendFailed
    case audioBackpressureExceeded
    case finishFailed(reason: String, partialPath: String?)
    case notRecording
    case noFramesRecorded
    case hdrRequiresHEVC
    case commitFailed(partialPath: String, reason: String)
    case writeFailed(reason: String, partialPath: String?)

    var errorDescription: String? {
        switch self {
        case .alreadyRecording: "A recording is already active."
        case .invalidDimensions: "The configured recording size is invalid."
        case .cannotAddVideoInput: "The video encoder could not be added."
        case .cannotAddAudioInput: "The audio encoder could not be added."
        case .cannotCreateBlackFrame: "A safe black recording frame could not be created."
        case .startFailed: "The video file could not be started."
        case .appendFailed: "A rendered frame could not be written."
        case .audioBackpressureExceeded: "Audio encoding fell behind for too long. The recording was stopped to avoid silent audio loss or broken synchronization."
        case .finishFailed(let reason, let partialPath):
            if let partialPath { "The recording could not be finalized: \(reason). An incomplete file was kept at \(partialPath)." }
            else { "The recording could not be finalized: \(reason)." }
        case .notRecording: "There is no active recording."
        case .noFramesRecorded: "No rendered frames arrived before recording stopped."
        case .hdrRequiresHEVC: "HDR recording requires the HEVC Main 10 codec."
        case .commitFailed(let partialPath, let reason): "The recording could not replace the selected file (\(reason)). The completed recording remains at \(partialPath)."
        case .writeFailed(let reason, let partialPath):
            if let partialPath { "Recording stopped after an error: \(reason). An incomplete file was kept at \(partialPath)." }
            else { "Recording stopped after an error: \(reason)." }
        }
    }
}
