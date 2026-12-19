#if DEBUG
@preconcurrency import AVFoundation
@preconcurrency import CoreImage
@preconcurrency import ReplayKit
import CoreMedia
import CoreVideo
import Foundation
import UIKit

/// All capture state belongs to sampleQueue. ReplayKit waits until we have consumed
/// each sample so an overloaded encoder cannot retain an unbounded number of frames.
final class SessionWriter: @unchecked Sendable {
    private enum MediaKind {
        case video
        case audio
    }

    private struct Sample: @unchecked Sendable {
        let buffer: CMSampleBuffer
        let kind: MediaKind
    }

    private final class ReviewClip {
        let directory: URL
        var audio: AVAudioFile?
        var nextImageSecond = 0

        init(directory: URL) {
            self.directory = directory
        }
    }

    private let movieURL: URL
    private let reviewDirectory: URL?
    private let failure: @Sendable (String) -> Void
    private let reviewFailure: @Sendable () -> Void
    private let sampleQueue = DispatchQueue(label: "debuggah.session-writer.samples")
    private let imageContext = CIContext()

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var startupSamples: [Sample] = []
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingVideoIndex = 0
    private var pendingAudio: [CMSampleBuffer] = []
    private var pendingAudioIndex = 0
    private var startTime: CMTime?
    private var lastVideoTime: CMTime?
    private var lastAudioTime: CMTime?
    private var sawVideo = false
    private var sawAudio = false
    private var started = false
    private var closing = false
    private var movieFinishStarted = false
    private var movieFinished = false
    private var reviewDisabled = false
    private var reviewClips: [Int: ReviewClip] = [:]
    private var microphoneBucket = 0
    private let epoch = Int64(Date().timeIntervalSince1970 * 1_000)
    private var retryScheduled = false
    private var firstBlockedAt: TimeInterval?
    private var timer: DispatchWorkItem?
    private var storedError: Error?
    private var finalResult: Result<Void, Error>?
    private var finishContinuations: [CheckedContinuation<Void, Error>] = []

    init(
        movie: URL,
        reviewDirectory: URL?,
        failure: @escaping @Sendable (String) -> Void,
        reviewFailure: @escaping @Sendable () -> Void
    ) throws {
        self.movieURL = movie
        self.failure = failure
        self.reviewFailure = reviewFailure

        if FileManager.default.fileExists(atPath: movie.path) {
            throw SessionWriterError.movieAlreadyExists
        }
        try FileManager.default.createDirectory(
            at: movie.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if let reviewDirectory {
            do {
                try FileManager.default.createDirectory(
                    at: reviewDirectory,
                    withIntermediateDirectories: true
                )
                self.reviewDirectory = reviewDirectory
            } catch {
                self.reviewDirectory = nil
                reviewDisabled = true
                reviewFailure()
            }
        } else {
            self.reviewDirectory = nil
        }
    }

    func receive(_ sample: CMSampleBuffer, type: RPSampleBufferType) {
        let kind: MediaKind
        switch type {
        case .video: kind = .video
        case .audioMic: kind = .audio
        default: return
        }

        let item = Sample(buffer: sample, kind: kind)
        sampleQueue.sync { consume(item) }
    }

    func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sampleQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: SessionWriterError.writerUnavailable)
                    return
                }
                if let finalResult = self.finalResult {
                    continuation.resume(with: finalResult)
                    return
                }
                self.finishContinuations.append(continuation)
                if let storedError = self.storedError {
                    self.closing = true
                    self.timer?.cancel()
                    self.timer = nil
                    self.closeReview()
                    self.finalResult = .failure(storedError)
                    self.resumeFinishContinuations(with: .failure(storedError))
                    return
                }
                guard !self.closing else { return }
                self.closing = true
                self.timer?.cancel()
                self.timer = nil

                guard self.sawVideo, self.sawAudio else {
                    self.fail(SessionWriterError.missingTrack.localizedDescription)
                    self.closeReview()
                    self.completeFinishIfReady()
                    return
                }
                self.closeReview()
                self.finishMovieWhenDrained()
            }
        }
    }

    private func consume(_ sample: Sample) {
        guard !closing, storedError == nil else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample.buffer)
        guard time.isValid, time.isNumeric, time.seconds.isFinite else {
            fail(SessionWriterError.invalidTimestamp.localizedDescription)
            return
        }

        switch sample.kind {
        case .video:
            if let lastVideoTime, CMTimeCompare(time, lastVideoTime) < 0 {
                fail(SessionWriterError.reorderedSamples.localizedDescription)
                return
            }
            lastVideoTime = time
            sawVideo = true
        case .audio:
            if let lastAudioTime, CMTimeCompare(time, lastAudioTime) < 0 {
                fail(SessionWriterError.reorderedSamples.localizedDescription)
                return
            }
            lastAudioTime = time
            sawAudio = true
        }

        if timer == nil, !started {
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, !self.started, self.storedError == nil else { return }
                self.fail(SessionWriterError.trackTimeout.localizedDescription)
            }
            timer = timeout
            sampleQueue.asyncAfter(deadline: .now() + 8, execute: timeout)
        }

        guard started else {
            // A permission or hardware issue can delay one track by several seconds.
            if sample.kind == .video, !sawAudio, startupSamples.count >= 4 { return }
            startupSamples.append(sample)
            if sawVideo, sawAudio { startMovie() }
            return
        }
        queueForMovie(sample)
        writeReview(sample)
    }

    private func startMovie() {
        guard !started, storedError == nil,
              let videoSample = startupSamples.first(where: { $0.kind == .video })?.buffer,
              let audioSample = startupSamples.first(where: { $0.kind == .audio })?.buffer,
              let videoDescription = CMSampleBufferGetFormatDescription(videoSample),
              let audioDescription = CMSampleBufferGetFormatDescription(audioSample) else {
            fail(SessionWriterError.invalidFormat.localizedDescription)
            return
        }

        do {
            let writer = try AVAssetWriter(outputURL: movieURL, fileType: .mp4)
            writer.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)

            let dimensions = CMVideoFormatDescriptionGetDimensions(videoDescription)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(dimensions.width),
                AVVideoHeightKey: Int(dimensions.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoMaxKeyFrameIntervalDurationKey: 1,
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]
            let stream = CMAudioFormatDescriptionGetStreamBasicDescription(audioDescription)?.pointee
            guard let stream, stream.mSampleRate > 0, stream.mChannelsPerFrame > 0 else {
                throw SessionWriterError.invalidFormat
            }
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: stream.mSampleRate,
                AVNumberOfChannelsKey: Int(stream.mChannelsPerFrame),
                AVEncoderBitRateKey: max(64_000, Int(stream.mChannelsPerFrame) * 64_000)
            ]
            let videoInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings,
                sourceFormatHint: videoDescription
            )
            let audioInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: audioSettings,
                sourceFormatHint: audioDescription
            )
            videoInput.expectsMediaDataInRealTime = true
            audioInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
                throw SessionWriterError.cannotAddInput
            }
            writer.add(videoInput)
            writer.add(audioInput)
            guard writer.startWriting() else {
                throw writer.error ?? SessionWriterError.writerUnavailable
            }
            let firstTime = startupSamples
                .map { CMSampleBufferGetPresentationTimeStamp($0.buffer) }
                .min(by: { CMTimeCompare($0, $1) < 0 })!
            writer.startSession(atSourceTime: firstTime)

            self.writer = writer
            self.videoInput = videoInput
            self.audioInput = audioInput
            self.startTime = firstTime
            self.started = true
            timer?.cancel()
            timer = nil
            let firstSamples = startupSamples
            startupSamples.removeAll(keepingCapacity: false)
            for sample in firstSamples {
                queueForMovie(sample)
                writeReview(sample)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func queueForMovie(_ sample: Sample) {
        switch sample.kind {
        case .video:
            if pendingVideo.count - pendingVideoIndex >= 5 { return }
            pendingVideo.append(sample.buffer)
        case .audio: pendingAudio.append(sample.buffer)
        }
        drainMovie(sample.kind)
    }

    private func drainMovie(_ kind: MediaKind) {
        guard let writer, storedError == nil, !movieFinishStarted else { return }
        if writer.status == .failed {
            fail(writer.error?.localizedDescription ?? SessionWriterError.appendFailed.localizedDescription)
            return
        }
        let input = kind == .video ? videoInput : audioInput
        guard let input else { return }

        switch kind {
        case .video:
            while pendingVideoIndex < pendingVideo.count, input.isReadyForMoreMediaData {
                let sample = pendingVideo[pendingVideoIndex]
                guard input.append(sample) else {
                    fail(writer.error?.localizedDescription ?? SessionWriterError.appendFailed.localizedDescription)
                    return
                }
                pendingVideoIndex += 1
            }
            compact(&pendingVideo, index: &pendingVideoIndex)
        case .audio:
            while pendingAudioIndex < pendingAudio.count, input.isReadyForMoreMediaData {
                let sample = pendingAudio[pendingAudioIndex]
                guard input.append(sample) else {
                    fail(writer.error?.localizedDescription ?? SessionWriterError.appendFailed.localizedDescription)
                    return
                }
                pendingAudioIndex += 1
            }
            compact(&pendingAudio, index: &pendingAudioIndex)
        }
        if pendingVideo.isEmpty && pendingAudio.isEmpty {
            firstBlockedAt = nil
            finishMovieWhenDrained()
        } else if !retryScheduled {
            let now = ProcessInfo.processInfo.systemUptime
            if let firstBlockedAt, now - firstBlockedAt > 5 {
                fail(writer.error?.localizedDescription ?? SessionWriterError.appendFailed.localizedDescription)
                return
            }
            if firstBlockedAt == nil { firstBlockedAt = now }
            retryScheduled = true
            sampleQueue.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak self] in
                guard let self else { return }
                self.retryScheduled = false
                self.drainMovie(.video)
                self.drainMovie(.audio)
            }
        }
    }

    private func finishMovieWhenDrained() {
        guard closing, !movieFinishStarted, storedError == nil,
              pendingVideoIndex == pendingVideo.count,
              pendingAudioIndex == pendingAudio.count,
              let writer, let videoInput, let audioInput else { return }
        movieFinishStarted = true
        videoInput.markAsFinished()
        audioInput.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self else { return }
            self.sampleQueue.async {
                guard let writer = self.writer else {
                    self.fail(SessionWriterError.writerUnavailable.localizedDescription)
                    return
                }
                if writer.status == .completed {
                    self.movieFinished = true
                    self.completeFinishIfReady()
                } else {
                    self.fail(writer.error?.localizedDescription ?? SessionWriterError.finishFailed.localizedDescription)
                }
            }
        }
    }

    private func writeReview(_ sample: Sample) {
        guard !reviewDisabled, reviewDirectory != nil,
              let startTime,
              let relative = seconds(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample.buffer), startTime)) else { return }
        let index = max(0, Int(relative / 10))
        // The first video of the next clip may precede the last audio of this one.
        // Keep both open until the microphone crosses that boundary.
        guard index >= microphoneBucket, let reviewDirectory else { return }
        do {
            if sample.kind == .audio, index > microphoneBucket {
                microphoneBucket = index
                for earlier in reviewClips.keys.sorted() where earlier < index {
                    try publish(earlier, suffix: "ready")
                }
            }
            guard index <= microphoneBucket + 1 || reviewClips.count < 2 else { return }
            if reviewClips[index] == nil {
                let stamp = epoch + Int64(index) * 10_000
                let dir = reviewDirectory.appendingPathComponent("\(stamp).part", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                        attributes: [.protectionKey: FileProtectionType.complete])
                reviewClips[index] = ReviewClip(directory: dir)
            }
            guard let clip = reviewClips[index] else { return }
            switch sample.kind {
            case .video:
                try writeReviewImage(sample.buffer, second: Int(relative) - 10 * index, in: clip)
            case .audio:
                try writeReviewAudio(sample.buffer, in: clip)
            }
        } catch {
            disableReview()
        }
    }

    private func writeReviewImage(_ sample: CMSampleBuffer, second: Int, in clip: ReviewClip) throws {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { return }
        guard second < 10, second >= clip.nextImageSecond else { return }
        let frame = CIImage(cvPixelBuffer: pixelBuffer)
        let scale = min(1, 1024 / max(frame.extent.width, frame.extent.height))
        let image = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = imageContext.createCGImage(image, from: image.extent) else {
            throw SessionWriterError.reviewImageFailed
        }
        guard let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85) else {
            throw SessionWriterError.reviewImageFailed
        }
        let name = String(format: "%05d.jpg", second)
        try jpeg.write(to: clip.directory.appendingPathComponent(name), options: .atomic)
        clip.nextImageSecond = second + 1
    }

    private func writeReviewAudio(_ sample: CMSampleBuffer, in clip: ReviewClip) throws {
        guard let description = sample.formatDescription else { throw SessionWriterError.invalidFormat }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sample.numSamples)
        guard count > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
            throw SessionWriterError.invalidFormat
        }
        pcm.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count),
                                                          into: pcm.mutableAudioBufferList) == noErr else {
            throw SessionWriterError.invalidFormat
        }
        if clip.audio == nil {
            let url = clip.directory.appendingPathComponent("mic.caf")
            clip.audio = try AVAudioFile(forWriting: url, settings: format.settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        }
        try clip.audio?.write(from: pcm)
    }

    private func publish(_ index: Int, suffix: String) throws {
        guard let clip = reviewClips[index] else { return }
        if clip.audio != nil {
            clip.audio = nil
            let final = clip.directory.deletingPathExtension().appendingPathExtension(suffix)
            try FileManager.default.moveItem(at: clip.directory, to: final)
        } else {
            try FileManager.default.removeItem(at: clip.directory)
        }
        reviewClips[index] = nil
    }

    private func closeReview() {
        do {
            for index in reviewClips.keys.sorted() {
                try publish(index, suffix: index == microphoneBucket ? "end" : "ready")
            }
        } catch {
            disableReview()
        }
    }

    private func disableReview() {
        guard !reviewDisabled else { return }
        reviewDisabled = true
        reviewFailure()
        for clip in reviewClips.values {
            clip.audio = nil
            try? FileManager.default.removeItem(at: clip.directory)
        }
        reviewClips.removeAll()
    }

    private func fail(_ message: String) {
        guard storedError == nil else { return }
        let error = SessionWriterError.message(message)
        storedError = error
        timer?.cancel()
        timer = nil
        writer?.cancelWriting()
        failure(message)
        if closing {
            closeReview()
            finalResult = .failure(error)
            resumeFinishContinuations(with: .failure(error))
        }
    }

    private func completeFinishIfReady() {
        guard closing, finalResult == nil else { return }
        if let storedError {
            finalResult = .failure(storedError)
        } else if movieFinished {
            finalResult = .success(())
        } else {
            return
        }
        resumeFinishContinuations(with: finalResult!)
    }

    private func resumeFinishContinuations(with result: Result<Void, Error>) {
        let continuations = finishContinuations
        finishContinuations.removeAll()
        continuations.forEach { $0.resume(with: result) }
    }

    private func compact(_ samples: inout [CMSampleBuffer], index: inout Int) {
        if index == samples.count {
            samples.removeAll(keepingCapacity: true)
            index = 0
        } else if index > 0 {
            samples.removeFirst(index)
            index = 0
        }
    }

    private func seconds(_ time: CMTime) -> Double? {
        guard time.isValid, time.isNumeric else { return nil }
        let value = time.seconds
        return value.isFinite ? value : nil
    }
}

private enum SessionWriterError: LocalizedError {
    case movieAlreadyExists
    case missingTrack
    case trackTimeout
    case invalidTimestamp
    case reorderedSamples
    case invalidFormat
    case cannotAddInput
    case appendFailed
    case finishFailed
    case writerUnavailable
    case reviewImageFailed
    case message(String)

    var errorDescription: String? {
        switch self {
        case .movieAlreadyExists: return "The movie file already exists."
        case .missingTrack: return "The recording needs both video and microphone audio."
        case .trackTimeout: return "Video and microphone audio did not both start within 8 seconds."
        case .invalidTimestamp: return "A sample has an invalid timestamp."
        case .reorderedSamples: return "A sample timestamp moved backwards."
        case .invalidFormat: return "A sample has an unsupported media format."
        case .cannotAddInput: return "The movie writer cannot add a media input."
        case .appendFailed: return "The movie writer could not append a sample."
        case .finishFailed: return "The movie writer could not finish the file."
        case .writerUnavailable: return "The movie writer is unavailable."
        case .reviewImageFailed: return "A review image could not be encoded."
        case let .message(value): return value
        }
    }
}
#endif
