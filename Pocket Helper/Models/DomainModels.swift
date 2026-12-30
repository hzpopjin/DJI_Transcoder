import CoreGraphics
import Foundation
import Photos

enum MediaScanWindow: Sendable {
    case today
    case recentSevenDays

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .recentSevenDays: String(localized: "Last 7 Days")
        }
    }

    func cutoff(referenceDate: Date = .now, calendar: Calendar = .current) -> Date {
        let startOfToday = calendar.startOfDay(for: referenceDate)
        switch self {
        case .today:
            return startOfToday
        case .recentSevenDays:
            return calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
        }
    }
}

enum AutoDetectionScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case photos
    case videos
    case photosAndVideos
    case off

    nonisolated var id: String { rawValue }

    nonisolated var title: String {
        switch self {
        case .photos: String(localized: "Photos")
        case .videos: String(localized: "Videos")
        case .photosAndVideos: String(localized: "Photos and Videos")
        case .off: String(localized: "Off")
        }
    }

    nonisolated var isAutomaticEnabled: Bool { self != .off }

    nonisolated func includes(_ kind: MediaKind) -> Bool {
        switch self {
        case .photos:
            kind == .photo || kind == .livePhoto
        case .videos:
            kind == .video
        case .photosAndVideos:
            true
        case .off:
            false
        }
    }
}

enum MediaKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case photo
    case video
    case livePhoto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: String(localized: "Photo")
        case .video: String(localized: "Video")
        case .livePhoto: String(localized: "Live Photo")
        }
    }

    var symbol: String {
        switch self {
        case .photo: "photo"
        case .video: "video"
        case .livePhoto: "livephoto"
        }
    }
}

enum ProcessingState: String, Codable, CaseIterable, Sendable {
    case discovered
    case waitingForConfirmation
    case queued
    case downloading
    case transcoding
    case validating
    case saving
    case readyToDelete
    case completed
    case paused
    case skipped
    case failed

    var title: String {
        switch self {
        case .discovered: String(localized: "Found")
        case .waitingForConfirmation: String(localized: "Awaiting Confirmation")
        case .queued: String(localized: "Queued")
        case .downloading: String(localized: "Downloading")
        case .transcoding: String(localized: "Compressing")
        case .validating: String(localized: "Validating")
        case .saving: String(localized: "Saving")
        case .readyToDelete: String(localized: "Ready to Delete Original")
        case .completed: String(localized: "Completed")
        case .paused: String(localized: "Paused")
        case .skipped: String(localized: "Skipped")
        case .failed: String(localized: "Failed")
        }
    }

    var isActive: Bool {
        [.queued, .downloading, .transcoding, .validating, .saving].contains(self)
    }

    var isHistoryRecord: Bool { !isActive }

    var isInProcessingQueue: Bool { isActive || self == .paused || self == .failed }
}

enum VideoQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case spaceSaving
    case balanced
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spaceSaving: String(localized: "Save Space")
        case .balanced: String(localized: "Balanced")
        case .high: String(localized: "High Quality")
        }
    }

    nonisolated var bitrateMultiplier: Double {
        switch self {
        case .spaceSaving: 0.8
        case .balanced: 1
        case .high: 1.25
        }
    }
}

struct VideoEncodingProfile: Sendable, Equatable {
    let width: Int
    let height: Int
    let frameRate: Double
    let targetBitrate: Double

    // The device-dependent HEVC preset can resize either edge beyond UHD.
    nonisolated var needsExplicitDimensions: Bool {
        max(width, height) > 3840 || min(width, height) > 2160
    }

    nonisolated static func make(
        size: CGSize, frameRate: Double, quality: VideoQuality, maximumSize: CGSize? = nil
    ) -> VideoEncodingProfile {
        var scale = 1.0
        if let maximumSize {
            scale = min(
                1,
                max(maximumSize.width, maximumSize.height) / max(size.width, size.height),
                min(maximumSize.width, maximumSize.height) / min(size.width, size.height)
            )
        }
        let width = max(2, Int(size.width * scale / 2) * 2)
        let height = max(2, Int(size.height * scale / 2) * 2)
        let fps = frameRate.isFinite && frameRate > 0 ? frameRate : 30
        return VideoEncodingProfile(
            width: width, height: height, frameRate: fps,
            targetBitrate: VideoBitratePolicy.targetBitrate(
                width: width, height: height, frameRate: fps, quality: quality
            )
        )
    }

    nonisolated func targetBytes(duration: TimeInterval) -> Int64? {
        guard duration.isFinite, duration > 0 else { return nil }
        return Int64(exactly: (max(1, duration) * targetBitrate / 8).rounded())
    }

    var experimentalFrameRate: Int? {
        let longEdge = max(width, height)
        let shortEdge = min(width, height)
        guard longEdge >= 3_800, shortEdge >= 2_100 else { return nil }
        if frameRate >= 100 { return 120 }
        if frameRate >= 50 { return 60 }
        return nil
    }
}

struct ExperimentalVideoConfirmation: Identifiable, Sendable, Equatable {
    let id: String
    let filename: String
    let frameRateMode: Int
    let targetBitrate: Double
}

enum VideoBitratePolicy {
    nonisolated static func targetBitrate(
        width: Int,
        height: Int,
        frameRate: Double,
        quality: VideoQuality = .balanced
    ) -> Double {
        baseBitrate(width: width, height: height)
            * frameRateMultiplier(frameRate)
            * quality.bitrateMultiplier
    }

    nonisolated static func baseBitrate(width: Int, height: Int) -> Double {
        let pixels = Double(max(1, width)) * Double(max(1, height))
        let p720 = Double(1280 * 720)
        let p1080 = Double(1920 * 1080)
        let p4K = Double(3840 * 2160)

        if pixels <= p720 {
            return 2_000_000 * pixels / p720
        }
        if pixels <= p1080 {
            return interpolate(pixels, from: p720, to: p1080, lower: 2_000_000, upper: 6_000_000)
        }
        if pixels <= p4K {
            return interpolate(pixels, from: p1080, to: p4K, lower: 6_000_000, upper: 16_000_000)
        }
        return 16_000_000 * pixels / p4K
    }

    nonisolated static func frameRateMultiplier(_ frameRate: Double) -> Double {
        let fps = max(1, frameRate)
        if fps <= 30 { return 1 }
        if fps <= 60 { return 1 + (fps - 30) / 60 }
        if fps <= 120 { return 1.5 + (fps - 60) / 120 }
        return 2
    }

    nonisolated private static func interpolate(
        _ value: Double,
        from lowerBound: Double,
        to upperBound: Double,
        lower: Double,
        upper: Double
    ) -> Double {
        let progress = (value - lowerBound) / (upperBound - lowerBound)
        return lower + (upper - lower) * progress
    }
}

enum PhotoQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case spaceSaving
    case balanced
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spaceSaving: String(localized: "Save Space")
        case .balanced: String(localized: "Balanced")
        case .high: String(localized: "High Quality")
        }
    }

    nonisolated var compressionQuality: Double {
        switch self {
        case .spaceSaving: 0.65
        case .balanced: 0.82
        case .high: 0.92
        }
    }
}

enum LiveMotionResolution: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case p1080
    case p720

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: String(localized: "Original Resolution")
        case .p1080: String(localized: "Up to 1080p")
        case .p720: String(localized: "Up to 720p")
        }
    }

    nonisolated var boundingSize: CGSize? {
        switch self {
        case .original: nil
        case .p1080: CGSize(width: 1920, height: 1080)
        case .p720: CGSize(width: 1280, height: 720)
        }
    }
}

enum FilenameRule: String, Codable, CaseIterable, Identifiable, Sendable {
    case originalWithSuffix
    case automaticCounter
    case customTemplate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .originalWithSuffix: String(localized: "Original Name + Suffix")
        case .automaticCounter: String(localized: "Automatic Numbering")
        case .customTemplate: String(localized: "Custom Template")
        }
    }
}

enum MessageSeverity: String, Codable, CaseIterable, Identifiable, Sendable {
    case warning
    case error

    var id: String { rawValue }
    var title: String { self == .error ? String(localized: "Error") : String(localized: "Warning") }
    var symbol: String { self == .error ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill" }
}

enum MessageAction: String, Codable, Sendable {
    case retry
    case openSettings
    case retryDownload
    case none
}

enum MediaSource: String, Codable, Sendable {
    case dji
    case other
}

struct MediaAssetDescriptor: Identifiable, Sendable {
    let id: String
    let kind: MediaKind
    let originalFilename: String
    let creationDate: Date?
    let estimatedBytes: Int64
    let pixelWidth: Int
    let pixelHeight: Int
    let source: MediaSource
    var duration: TimeInterval = 0
    var frameRateHint: Double = 30
    var motionSize: CGSize?
}

extension MediaAssetDescriptor {
    init(asset: PHAsset, resource: PHAssetResource, estimatedBytes: Int64, source: MediaSource, motion: PHAssetResource?) {
        id = asset.localIdentifier
        kind = asset.mediaSubtypes.contains(.photoLive) ? .livePhoto : (asset.mediaType == .video ? .video : .photo)
        originalFilename = resource.originalFilename
        creationDate = asset.creationDate
        self.estimatedBytes = estimatedBytes
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        self.source = source
        duration = asset.duration
        frameRateHint = asset.mediaSubtypes.contains(.videoHighFrameRate) ? 120 : 30
        if let motion, motion.pixelWidth > 0, motion.pixelHeight > 0 {
            motionSize = CGSize(width: motion.pixelWidth, height: motion.pixelHeight)
        }
    }
}

struct AssetSelectionResolution: Sendable {
    let descriptors: [MediaAssetDescriptor]
    let unsupportedCount: Int
    let outputCount: Int
}

struct AssetDiscoveryResult: Sendable {
    let descriptors: [MediaAssetDescriptor]
    let observedIdentifiers: Set<String>
    let sourceAlbumFound: Bool

    static let noSourceAlbum = AssetDiscoveryResult(
        descriptors: [],
        observedIdentifiers: [],
        sourceAlbumFound: false
    )
}

/// Synchronizes the three callbacks involved in a PhotoKit resource request.
///
/// PhotoKit can deliver completion immediately, while task cancellation can
/// happen between installing the continuation and receiving the request ID.
/// Keeping this transition state explicit makes it impossible to install a
/// continuation or request ID after the request has already terminated.
nonisolated struct ResourceRequestLifecycle: Sendable, Equatable {
    private(set) var isTerminated = false
    private(set) var continuationInstalled = false
    private(set) var requestIDInstalled = false

    mutating func installContinuation() -> Bool {
        guard !isTerminated else { return false }
        continuationInstalled = true
        return true
    }

    mutating func installRequestID() -> Bool {
        guard !isTerminated else { return false }
        requestIDInstalled = true
        return true
    }

    mutating func terminate() {
        isTerminated = true
    }
}

struct AutomaticScanCheckpoint: Sendable, Equatable {
    var baselineEstablished: Bool
    var seenIdentifiers: Set<String>

    init(baselineEstablished: Bool = false, seenIdentifiers: Set<String> = []) {
        self.baselineEstablished = baselineEstablished
        self.seenIdentifiers = seenIdentifiers
    }

    mutating func record(observedIdentifiers: Set<String>) {
        baselineEstablished = true
        seenIdentifiers.formUnion(observedIdentifiers)
    }

    func shouldInclude(identifier: String) -> Bool {
        !baselineEstablished || !seenIdentifiers.contains(identifier)
    }
}

struct PickerAssetResolution: Sendable {
    let identifiers: [String]
    let unresolvedCount: Int
}

struct DownloadedMedia: Sendable {
    let descriptor: MediaAssetDescriptor
    let primaryURL: URL
    let pairedVideoURL: URL?
    let creationDate: Date?
    let location: SendableLocation?
}

struct SendableLocation: Sendable {
    let latitude: Double
    let longitude: Double
    let altitude: Double
}

struct TranscodeResult: Sendable {
    let primaryURL: URL
    let pairedVideoURL: URL?
    let originalBytes: Int64
    let outputBytes: Int64
    let warnings: [String]

    nonisolated var bytesSaved: Int64 { max(0, originalBytes - outputBytes) }
}

enum PipelineError: LocalizedError, Sendable {
    case permissionDenied
    case resourceMissing(String)
    case downloadFailed(String)
    case unsupported(String)
    case transcodeFailed(String)
    case validationFailed(String)
    case noSavings
    case saveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .permissionDenied: String(localized: "Full photo library access is required")
        case .resourceMissing(let detail): String(localized: "Original resource not found: \(detail)")
        case .downloadFailed(let detail): String(localized: "Failed to download the original: \(detail)")
        case .unsupported(let detail): String(localized: "This media isn't supported: \(detail)")
        case .transcodeFailed(let detail): String(localized: "Compression failed: \(detail)")
        case .validationFailed(let detail): String(localized: "Output validation failed: \(detail)")
        case .noSavings: String(localized: "No space saved after compression")
        case .saveFailed(let detail): String(localized: "Failed to save to Photos: \(detail)")
        case .cancelled: String(localized: "Processing canceled")
        }
    }
}
