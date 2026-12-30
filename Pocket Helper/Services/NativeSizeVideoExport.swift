import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

extension MediaTranscoder {
    /// Keep the source raster and presentation timestamps, including gaps in variable-rate screen recordings.
    func exportNativeSizeVideo(
        _ asset: AVAsset, to url: URL, profile: VideoEncodingProfile, duration: CMTime,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw PipelineError.unsupported(String(localized: "The media has no convertible video track"))
        }
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = duration.timescale
        writer.metadata = try await asset.load(.metadata)
        let unsupported = PipelineError.unsupported(String(localized: "This device can't encode HEVC at the original resolution"))
        let size = try await video.load(.naturalSize)
        let descriptions = try await video.load(.formatDescriptions)
        let characteristics = try await video.load(.mediaCharacteristics)
        let tenBit = characteristics.contains(.containsHDRVideo)
            || descriptions.contains { (MetadataValidator.bitDepth(from: $0) ?? 8) >= 10 }
        let pixelFormat = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let videoOutput = AVAssetReaderTrackOutput(
            track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
        )
        var compression: [String: Any] = [AVVideoAverageBitRateKey: Int(profile.targetBitrate.rounded())]
        if tenBit { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel }
        // Encode in track coordinates. Applying the display transform here too would rotate portrait videos twice.
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width.rounded()),
            AVVideoHeightKey: Int(size.height.rounded()),
            AVVideoCompressionPropertiesKey: compression
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw unsupported }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.transform = try await video.load(.preferredTransform)
        videoInput.mediaTimeScale = try await video.load(.naturalTimeScale)
        var tracks = [(output: videoOutput, input: videoInput)]
        for type in [AVMediaType.audio, .metadata] {
            for track in try await asset.loadTracks(withMediaType: type) {
                guard let format = try await track.load(.formatDescriptions).first else {
                    throw PipelineError.unsupported(String(localized: "Can't read the original audio or metadata track"))
                }
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                let input = AVAssetWriterInput(mediaType: type, outputSettings: nil, sourceFormatHint: format)
                tracks.append((output, input))
            }
        }
        for (output, input) in tracks {
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output), writer.canAdd(input) else { throw unsupported }
            reader.add(output)
            writer.add(input)
        }

        try Task.checkCancellation()
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard writer.startWriting() else { throw writer.error ?? unsupported }
        guard reader.startReading() else { throw reader.error ?? unsupported }
        writer.startSession(atSourceTime: .zero)

        // Interleave ready tracks. Limit the lifetime of every decoded buffer to one append.
        var nextUpdate = ContinuousClock.now
        while !tracks.isEmpty {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? unsupported }
            guard reader.status != .failed else { throw reader.error ?? unsupported }
            var advanced = false
            for index in tracks.indices.reversed() {
                let (output, input) = tracks[index]
                guard input.isReadyForMoreMediaData else { continue }
                advanced = true
                try autoreleasepool {
                    guard let sample = output.copyNextSampleBuffer() else {
                        if let error = reader.error { throw error }
                        input.markAsFinished()
                        tracks.remove(at: index)
                        return
                    }
                    guard input.append(sample) else { throw writer.error ?? unsupported }
                    if input === videoInput, ContinuousClock.now >= nextUpdate {
                        let fraction = sample.presentationTimeStamp.seconds / duration.seconds
                        progress(0.05 + 0.94 * min(1, max(0, fraction)))
                        nextUpdate = .now + .milliseconds(250)
                    }
                }
            }
            if !advanced { try await Task.sleep(for: .milliseconds(5)) }
        }
        guard reader.status == .completed else { throw reader.error ?? unsupported }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? unsupported }
    }
}
