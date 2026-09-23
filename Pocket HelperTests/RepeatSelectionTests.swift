import Foundation
import SwiftData
import XCTest
@testable import Pocket_Helper

@MainActor
final class RepeatSelectionTests: XCTestCase {
    // Match the app's service lifetime, as in QueueResetTests.
    private static var retainedFixtures: [Fixture] = []

    func testHistorySelectionRequiresConfirmationEvenWithAutoConvertEnabled() throws {
        let fixture = try makeFixture()
        fixture.coordinator.settings.autoConvert = true
        let descriptor = fixture.descriptor()
        let job = fixture.insert(descriptor, state: .completed)
        try fixture.context.save()

        fixture.select([descriptor])

        XCTAssertTrue(fixture.coordinator.showsInitialPreview)
        XCTAssertEqual(fixture.coordinator.pendingInitialDescriptors.map(\.id), [descriptor.id])
        XCTAssertEqual(fixture.coordinator.pendingPreviouslyProcessedIdentifiers, [descriptor.id])
        XCTAssertEqual(job.state, .completed)
        XCTAssertEqual(job.outputLocalIdentifier, "previous-output")
        XCTAssertFalse(fixture.coordinator.isProcessing)
    }

    func testCancelKeepsHistoryAndClearsRepeatWarning() throws {
        let fixture = try makeFixture()
        let descriptor = fixture.descriptor()
        let job = fixture.insert(descriptor, state: .readyToDelete)
        try fixture.context.save()
        let updatedAt = job.updatedAt

        fixture.select([descriptor])
        fixture.coordinator.completeInitialScanWithoutProcessing()

        XCTAssertEqual(job.state, .readyToDelete)
        XCTAssertEqual(job.updatedAt, updatedAt)
        XCTAssertEqual(job.outputLocalIdentifier, "previous-output")
        XCTAssertEqual(job.outputBytes, 400)
        XCTAssertFalse(fixture.coordinator.showsInitialPreview)
        XCTAssertTrue(fixture.coordinator.pendingPreviouslyProcessedIdentifiers.isEmpty)
    }

    func testConfirmReusesRecordAndClearsPreviousResultBeforeProcessing() async throws {
        let fixture = try makeFixture()
        let descriptor = fixture.descriptor()
        let job = fixture.insert(descriptor, state: .readyToDelete)
        try fixture.context.save()
        let savedID = job.persistentModelID

        fixture.select([descriptor])
        fixture.coordinator.confirmInitialBatch()
        // Stop before the processing task's first actor turn: these tests must
        // never access or modify the user's photo library.
        fixture.coordinator.pauseProcessing()

        let reader = ModelContext(fixture.container)
        let jobs = try reader.fetch(FetchDescriptor<MediaJob>())
        let queued = try XCTUnwrap(jobs.first)
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(queued.persistentModelID, savedID)
        XCTAssertEqual(queued.state, .queued)
        XCTAssertEqual(queued.progress, 0)
        XCTAssertNil(queued.outputLocalIdentifier)
        XCTAssertNil(queued.outputFilename)
        XCTAssertNil(queued.completedAt)
        XCTAssertNil(queued.errorDetails)
        XCTAssertEqual(queued.outputBytes, 0)
        XCTAssertEqual(queued.savedBytes, 0)
        XCTAssertEqual(fixture.coordinator.readyToDeleteCount, 0)
        XCTAssertTrue(fixture.coordinator.pendingPreviouslyProcessedIdentifiers.isEmpty)
        await Task.yield()
    }

    func testMixedSelectionKeepsNewAndHistoricalMediaButSkipsQueueDuplicates() throws {
        let fixture = try makeFixture()
        let previous = fixture.descriptor()
        fixture.insert(previous, state: .completed)
        let fresh = fixture.descriptor(source: .other)
        let queued = fixture.descriptor()
        fixture.insert(queued, state: .queued)
        try fixture.context.save()

        fixture.select([previous, fresh, queued])

        XCTAssertEqual(Set(fixture.coordinator.pendingInitialDescriptors.map(\.id)), [previous.id, fresh.id])
        XCTAssertEqual(fixture.coordinator.pendingPreviouslyProcessedIdentifiers, [previous.id])
        XCTAssertEqual(fixture.coordinator.pendingNonDJICount, 1)
        let messages = try fixture.context.fetch(FetchDescriptor<AppMessage>())
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.details, String(localized: "\(1) already in queue"))
    }

    func testEveryPendingStateRemainsProtectedFromDuplicateSelection() throws {
        let fixture = try makeFixture()
        let states: [ProcessingState] = [.queued, .downloading, .transcoding, .validating, .saving, .paused, .failed]
        let descriptors = states.map { state in
            let descriptor = fixture.descriptor()
            fixture.insert(descriptor, state: state)
            return descriptor
        }
        try fixture.context.save()

        fixture.select(descriptors)

        XCTAssertFalse(fixture.coordinator.showsInitialPreview)
        XCTAssertTrue(fixture.coordinator.pendingInitialDescriptors.isEmpty)
        XCTAssertEqual(try fixture.context.fetchCount(FetchDescriptor<MediaJob>()), states.count)
    }

    func testSkippedMediaCanBeSelectedAgainWithHistoryWarning() throws {
        let fixture = try makeFixture()
        let descriptor = fixture.descriptor()
        fixture.insert(descriptor, state: .skipped)
        try fixture.context.save()

        fixture.select([descriptor])

        XCTAssertTrue(fixture.coordinator.showsInitialPreview)
        XCTAssertEqual(fixture.coordinator.pendingPreviouslyProcessedIdentifiers, [descriptor.id])
    }

    func testConfirmationRechecksQueueStateBeforeReusingHistory() async throws {
        let fixture = try makeFixture()
        let descriptor = fixture.descriptor()
        let job = fixture.insert(descriptor, state: .completed)
        try fixture.context.save()
        fixture.select([descriptor])
        // Another action queued this source while the preview was open.
        job.state = .queued
        job.progress = 0.3
        try fixture.context.save()

        fixture.coordinator.confirmInitialBatch()
        fixture.coordinator.pauseProcessing()

        XCTAssertEqual(job.progress, 0.3)
        XCTAssertEqual(job.outputLocalIdentifier, "previous-output")
        XCTAssertEqual(try fixture.context.fetchCount(FetchDescriptor<MediaJob>()), 1)
        await Task.yield()
    }

    private func makeFixture() throws -> Fixture {
        let fixture = try Fixture()
        Self.retainedFixtures.append(fixture)
        return fixture
    }

    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let context: ModelContext
        let coordinator: ProcessingCoordinator

        init() throws {
            container = try ModelContainer(
                for: MediaJob.self, AppMessage.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            context = ModelContext(container)
            context.autosaveEnabled = false
            let defaults = UserDefaults(suiteName: "RepeatSelectionTests.\(UUID().uuidString)")!
            let settings = AppSettings(defaults: defaults)
            settings.autoConvert = false
            coordinator = ProcessingCoordinator(
                settings: settings,
                messageCenter: MessageCenter(),
                photoLibrary: PhotoLibraryService(),
                transcoder: MediaTranscoder()
            )
            coordinator.configure(context: context)
        }

        func descriptor(source: MediaSource = .dji) -> MediaAssetDescriptor {
            MediaAssetDescriptor(
                id: "repeat-test-\(UUID().uuidString)", kind: .video,
                originalFilename: "DJI_TEST.MOV", creationDate: .now,
                estimatedBytes: 1_000, pixelWidth: 1920, pixelHeight: 1080,
                source: source
            )
        }

        @discardableResult
        func insert(_ descriptor: MediaAssetDescriptor, state: ProcessingState) -> MediaJob {
            let job = MediaJob(descriptor: descriptor, state: state)
            job.outputLocalIdentifier = "previous-output"
            job.outputFilename = "previous-output.MOV"
            job.outputBytes = 400
            job.progress = 1
            job.completedAt = .now
            job.errorDetails = "previous-warning"
            context.insert(job)
            return job
        }

        func select(_ descriptors: [MediaAssetDescriptor]) {
            coordinator.importResolvedSelection(AssetSelectionResolution(
                descriptors: descriptors, unsupportedCount: 0, outputCount: 0
            ))
        }
    }
}
