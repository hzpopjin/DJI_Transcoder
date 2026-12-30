import CoreGraphics
import Foundation

/// A preview only. Savings and deletion eligibility always use the validated file sizes.
nonisolated struct OutputSizeEstimate {
    let videoQuality: VideoQuality
    let photoQuality: PhotoQuality
    let liveResolution: LiveMotionResolution

    func total(for items: [MediaAssetDescriptor], frameRates: [String: Double] = [:]) -> Int64? {
        guard !items.isEmpty else { return nil }
        var total: Int64 = 0
        for item in items {
            guard let bytes = bytes(for: item, frameRate: frameRates[item.id]),
                  bytes > 0, bytes <= Int64.max - total else { return nil }
            total += bytes
        }
        return total
    }

    func bytes(for item: MediaAssetDescriptor, frameRate: Double? = nil) -> Int64? {
        guard item.pixelWidth > 0, item.pixelHeight > 0 else { return nil }
        let size = CGSize(width: item.pixelWidth, height: item.pixelHeight)
        switch item.kind {
        case .video:
            let profile = VideoEncodingProfile.make(
                size: size, frameRate: frameRate ?? item.frameRateHint, quality: videoQuality
            )
            guard let target = profile.targetBytes(duration: item.duration) else { return nil }
            // Preset exports limit the entire file. The native writer targets video only.
            if profile.needsExplicitDimensions {
                return Int64(exactly: (Double(target) + item.duration * 128_000 / 8).rounded())
            }
            return target
        case .photo:
            return stillBytes(size: size)
        case .livePhoto:
            // PhotoKit often reports zero duration for the still asset of a Live Photo.
            let motion = VideoEncodingProfile.make(
                size: item.motionSize ?? size, frameRate: 30, quality: videoQuality,
                maximumSize: liveResolution.boundingSize
            )
            guard let still = stillBytes(size: size),
                  let video = motion.targetBytes(duration: item.duration > 0 ? item.duration : 3),
                  video <= Int64.max - still else { return nil }
            return still + video
        }
    }

    private func stillBytes(size: CGSize) -> Int64? {
        // HEIF is quality-based. Use an approximate byte density without decoding the photo.
        let bytesPerPixel: Double = switch photoQuality {
        case .spaceSaving: 0.08
        case .balanced: 0.12
        case .high: 0.20
        }
        return Int64(exactly: max(1, (size.width * size.height * bytesPerPixel).rounded()))
    }
}
