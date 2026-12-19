#if DEBUG
import AVFoundation
import CoreMedia
import CoreVideo
import Darwin
import ReplayKit
import XCTest
@testable import Debuggah

final class SessionWriterTests: XCTestCase {
    func testPreservesTimestampsAcrossInterruptionAndWritesReviewClips() async throws {
        let root = try temporaryDirectory()
        let movie = root.appendingPathComponent("session.mp4")
        let review = root.appendingPathComponent("review", isDirectory: true)
        let failureCalled = expectation(description: "movie failure")
        failureCalled.isInverted = true
        let reviewFailureCalled = expectation(description: "review failure")
        reviewFailureCalled.isInverted = true
        let writer = try SessionWriter(
            movie: movie,
            reviewDirectory: review,
            failure: { _ in failureCalled.fulfill() },
            reviewFailure: { reviewFailureCalled.fulfill() }
        )

        for second: Int64 in [0, 1, 2, 12, 13] {
            writer.receive(try videoSample(at: second), type: .video)
            writer.receive(try audioSample(at: second), type: .audioMic)
        }
        try await writer.finish()

        let asset = AVURLAsset(url: movie)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        let reader = try AVAssetReader(asset: asset)
        // Decoding excludes empty sample buffers that signal gaps between fragments.
        let output = AVAssetReaderTrackOutput(
            track: try XCTUnwrap(tracks.first),
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        }
        XCTAssertEqual(reader.status, .completed, reader.error?.localizedDescription ?? "Reading the saved video failed")
        XCTAssertEqual(times.count, 5)
        for (actual, expected) in zip(times, [0, 1, 2, 12, 13]) {
            XCTAssertEqual(actual, Double(expected), accuracy: 0.1)
        }

        let clipDirectories = try FileManager.default.contentsOfDirectory(
            at: review,
            includingPropertiesForKeys: [.isDirectoryKey]
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(clipDirectories.map(\.pathExtension).sorted(), ["end", "ready"])
        for directory in clipDirectories {
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("mic.caf").path))
            let images = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "jpg" }
            XCTAssertFalse(images.isEmpty)
        }
        let ready = try XCTUnwrap(clipDirectories.first { $0.pathExtension == "ready" })
        let end = try XCTUnwrap(clipDirectories.first { $0.pathExtension == "end" })
        XCTAssertEqual(try imageNames(in: ready), ["00000.jpg", "00001.jpg", "00002.jpg"])
        XCTAssertEqual(try imageNames(in: end), ["00002.jpg", "00003.jpg"])
        await fulfillment(of: [failureCalled, reviewFailureCalled], timeout: 0.1)
    }

    func testStoppingBetweenVideoAndMicKeepsTheFinalSpokenClip() async throws {
        let root = try temporaryDirectory()
        let review = root.appendingPathComponent("review")
        let writer = try SessionWriter(movie: root.appendingPathComponent("edge.mp4"),
            reviewDirectory: review, failure: { _ in }, reviewFailure: {})
        writer.receive(try videoSample(at: 0), type: .video)
        writer.receive(try audioSample(at: 0), type: .audioMic)
        writer.receive(try videoSample(at: 10), type: .video)
        try await writer.finish()
        let folders = try FileManager.default.contentsOfDirectory(at: review, includingPropertiesForKeys: nil)
        XCTAssertEqual(folders.map(\.pathExtension), ["end"])
        let url = try XCTUnwrap(folders.first).appendingPathComponent("mic.caf")
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 1024)
    }

    func testAudioCanLeadTheFirstVideo() async throws {
        let root = try temporaryDirectory()
        let file = root.appendingPathComponent("offset.mp4")
        let writer = try SessionWriter(movie: file, reviewDirectory: nil, failure: { _ in }, reviewFailure: {})
        for second: Int64 in 0...4 {
            writer.receive(try audioSample(at: second), type: .audioMic)
        }
        writer.receive(try videoSample(at: 4), type: .video)
        writer.receive(try videoSample(at: 5), type: .video)
        writer.receive(try audioSample(at: 5), type: .audioMic)
        try await writer.finish()
        let movie = AVURLAsset(url: file)
        let video = try await movie.loadTracks(withMediaType: .video)
        let mic = try await movie.loadTracks(withMediaType: .audio)
        // A leading empty edit can render black frames at t=0. Find the actual media.
        let videoEdits = try await XCTUnwrap(video.first).load(.segments)
        let micEdits = try await XCTUnwrap(mic.first).load(.segments)
        let screenTime = try XCTUnwrap(videoEdits.first { !$0.isEmpty }).timeMapping.target.start.seconds
        let micTime = try XCTUnwrap(micEdits.first { !$0.isEmpty }).timeMapping.target.start.seconds
        XCTAssertEqual(screenTime - micTime, 4, accuracy: 0.06)
    }

    func testFinishReportsMissingAudio() async throws {
        let root = try temporaryDirectory()
        let failureCalled = expectation(description: "failure callback")
        let writer = try SessionWriter(
            movie: root.appendingPathComponent("session.mp4"),
            reviewDirectory: nil,
            failure: { _ in failureCalled.fulfill() },
            reviewFailure: {}
        )
        writer.receive(try videoSample(at: 0), type: .video)

        do {
            try await writer.finish()
            XCTFail("finish should fail without microphone audio")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("microphone audio"))
        }
        await fulfillment(of: [failureCalled], timeout: 1)
    }

    func testReviewFailureDoesNotStopMovie() async throws {
        let root = try temporaryDirectory()
        let badReviewPath = root.appendingPathComponent("review-file")
        try Data([1]).write(to: badReviewPath)
        let reviewFailureCalled = expectation(description: "review failure callback")
        let movieFailureCalled = expectation(description: "movie failure")
        movieFailureCalled.isInverted = true
        let writer = try SessionWriter(
            movie: root.appendingPathComponent("session.mp4"),
            reviewDirectory: badReviewPath,
            failure: { _ in movieFailureCalled.fulfill() },
            reviewFailure: { reviewFailureCalled.fulfill() }
        )
        for second: Int64 in [0, 1] {
            writer.receive(try videoSample(at: second), type: .video)
            writer.receive(try audioSample(at: second), type: .audioMic)
        }
        try await writer.finish()

        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("session.mp4").path))
        await fulfillment(of: [reviewFailureCalled, movieFailureCalled], timeout: 0.1)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func imageNames(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }
            .map(\.lastPathComponent)
            .sorted()
    }

    private func videoSample(at second: Int64) throws -> CMSampleBuffer {
        let width = 64
        let height = 64
        let attributes = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw TestError.couldNotCreateVideo
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(baseAddress, Int32(second * 20), CVPixelBufferGetBytesPerRow(pixelBuffer) * height)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &description
        ) == noErr, let description else {
            throw TestError.couldNotCreateVideo
        }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: second, timescale: 1),
            decodeTimeStamp: .invalid
        )
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: description,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        ) == noErr, let sample else {
            throw TestError.couldNotCreateVideo
        }
        return sample
    }

    private func audioSample(at second: Int64) throws -> CMSampleBuffer {
        let frames = 1_024
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &description,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            throw TestError.couldNotCreateAudio
        }

        let values = (0..<frames).map { index in
            Int16(sin(Double(index) * 2 * .pi * 440 / 48_000) * 8_000)
        }
        let bytes = values.withUnsafeBytes { Data($0) }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: bytes.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: bytes.count,
            flags: 0,
            blockBufferOut: &block
        ) == noErr, let block else {
            throw TestError.couldNotCreateAudio
        }
        let copyStatus = bytes.withUnsafeBytes { rawBuffer in
            CMBlockBufferReplaceDataBytes(
                with: rawBuffer.baseAddress!,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: bytes.count
            )
        }
        guard copyStatus == noErr else { throw TestError.couldNotCreateAudio }

        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: Int64(frames), timescale: 48_000),
            presentationTimeStamp: CMTime(value: second, timescale: 1),
            decodeTimeStamp: .invalid
        )
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: frames,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sample
        ) == noErr, let sample else {
            throw TestError.couldNotCreateAudio
        }
        return sample
    }

    private enum TestError: Error {
        case couldNotCreateVideo
        case couldNotCreateAudio
    }
}
#endif
