import CoreGraphics
import XCTest
@testable import Pocket_Helper

final class OutputSizeEstimateTests: XCTestCase {
    private let balanced = OutputSizeEstimate(
        videoQuality: .balanced, photoQuality: .balanced, liveResolution: .original
    )

    private func item(
        _ kind: MediaKind, width: Int = 3840, height: Int = 2160, duration: Double = 0
    ) -> MediaAssetDescriptor {
        MediaAssetDescriptor(
            id: kind.rawValue, kind: kind, originalFilename: "fixture", creationDate: nil,
            estimatedBytes: 0, pixelWidth: width, pixelHeight: height, source: .other, duration: duration
        )
    }

    func testNativeSizeExportUsesBothEdgesRegardlessOfOrientation() {
        for size in [CGSize(width: 4096, height: 2304), CGSize(width: 2304, height: 4096),
                     CGSize(width: 4096, height: 1716), CGSize(width: 2500, height: 2500)] {
            let profile = VideoEncodingProfile.make(size: size, frameRate: 21.693, quality: .balanced)
            XCTAssertTrue(profile.needsExplicitDimensions)
            XCTAssertEqual(profile.width, Int(size.width))
            XCTAssertEqual(profile.height, Int(size.height))
            XCTAssertEqual(profile.frameRate, 21.693)
        }
        for size in [CGSize(width: 3840, height: 2160), CGSize(width: 2160, height: 3840)] {
            XCTAssertFalse(VideoEncodingProfile.make(size: size, frameRate: 60, quality: .high).needsExplicitDimensions)
        }
    }

    func testLargeScreenRecordingHasImmediateEstimateWithoutOriginalByteCount() throws {
        let video = item(.video, width: 4096, height: 2304, duration: 185.469166)
        let estimate = try XCTUnwrap(balanced.total(for: [video]))
        XCTAssertEqual(Double(estimate), 425_000_000, accuracy: 100_000)
        XCTAssertEqual(estimate, balanced.total(for: [video], frameRates: [video.id: 21.693]))
    }

    func testFrameRateAndQualityRefinePreviewUsingTheEncoderPolicy() {
        let video = item(.video, duration: 10)
        XCTAssertEqual(balanced.total(for: [video]), 20_000_000)
        XCTAssertEqual(balanced.total(for: [video], frameRates: [video.id: 60]), 30_000_000)
        let high = OutputSizeEstimate(videoQuality: .high, photoQuality: .balanced, liveResolution: .original)
        XCTAssertEqual(high.total(for: [video]), 25_000_000)
        let saving = OutputSizeEstimate(videoQuality: .spaceSaving, photoQuality: .balanced, liveResolution: .original)
        XCTAssertEqual(saving.total(for: [video]), 16_000_000)
    }

    func testLargeBatchUses64BitCounts() {
        let video = item(.video, duration: 3_600)
        XCTAssertEqual(balanced.total(for: [video, video]), 14_400_000_000)
    }

    func testMixedBatchCountsBothPartsOfLivePhotoAndAppliesMotionLimit() throws {
        let photo = item(.photo)
        let video = item(.video, duration: 10)
        var live = item(.livePhoto)
        live.motionSize = CGSize(width: 1080, height: 1920)
        let still = try XCTUnwrap(balanced.bytes(for: photo))
        XCTAssertEqual(balanced.bytes(for: live), still + 2_250_000)
        let small = OutputSizeEstimate(videoQuality: .balanced, photoQuality: .balanced, liveResolution: .p720)
        XCTAssertEqual(small.total(for: [video, photo, live]), 20_000_000 + 2 * still + 750_000)
        let high = OutputSizeEstimate(videoQuality: .balanced, photoQuality: .high, liveResolution: .original)
        XCTAssertGreaterThan(try XCTUnwrap(high.bytes(for: photo)), still)
    }

    func testIncompleteOrInvalidMetadataDoesNotReportPartialTotal() {
        XCTAssertNil(balanced.total(for: []))
        XCTAssertNil(balanced.total(for: [item(.photo), item(.video, duration: 0)]))
        XCTAssertNil(balanced.total(for: [item(.photo, width: 0)]))
        for duration in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertNil(balanced.total(for: [item(.video, duration: duration)]))
        }
    }
}
