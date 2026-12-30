import BackgroundTasks
import Combine
import Foundation
import Photos
import PhotosUI
import SwiftData
import SwiftUI

@MainActor
final class ProcessingCoordinator: ObservableObject {
    static let backgroundTaskPattern = "com.jilllees.djihelper.transcode.*"
    nonisolated static let automaticScanCooldown: TimeInterval = 45
    private static let persistedBackgroundIdentifiersKey = "PocketHelper.pendingBackgroundTaskIdentifiers"

    @Published private(set) var authorizationStatus: PHAuthorizationStatus
    @Published private(set) var isScanning = false
    @Published private(set) var isImportingSelection = false
    @Published private(set) var isProcessing = false
    @Published private(set) var isQueuePaused = false
    @Published private(set) var overallProgress = 0.0
    @Published private(set) var currentFilename: String?
    @Published var pendingInitialDescriptors: [MediaAssetDescriptor] = []
    @Published private(set) var pendingScanTitle = String(localized: "Recently Added Media")
    @Published private(set) var pendingNonDJICount = 0
    @Published private(set) var pendingPreviouslyProcessedIdentifiers = Set<String>()
    @Published var showsInitialPreview = false
    @Published private(set) var deleteConfirmationRequestID: UUID?
    @Published private(set) var experimentalVideoConfirmation: ExperimentalVideoConfirmation?

    #if DEBUG
    @Published var debugSimulateNotDetermined = false
    #endif

    var effectiveAuthorizationStatus: PHAuthorizationStatus {
        #if DEBUG
        if debugSimulateNotDetermined { return .notDetermined }
        #endif
        return authorizationStatus
    }

    let settings: AppSettings
    let messageCenter: MessageCenter

    private let photoLibrary: PhotoLibraryService
    private let transcoder: MediaTranscoder
    private var modelContext: ModelContext?
    private var processingTask: Task<Void, Never>?
    private var backgroundTaskStorage: AnyObject?
    private var pendingLaunchedBackgroundTaskStorage: AnyObject?
    private var submittedBackgroundIdentifier: String?
    private var registeredBackgroundIdentifiers = Set<String>()
    private var backgroundQueueIdentifiers: [String] = []
    private var backgroundTitle: String?
    private var backgroundSubtitle: String?
    private var currentJobIdentifier: String?
    private var pendingRemovalIdentifier: String?
    private var lastAutomaticScanDate: Date?
    private var experimentalConfirmationContinuation: CheckedContinuation<Bool, Never>?
    private var confirmedExperimentalVideoIdentifiers = Set<String>()

    init(
        settings: AppSettings,
        messageCenter: MessageCenter,
        photoLibrary: PhotoLibraryService,
        transcoder: MediaTranscoder
    ) {
        self.settings = settings
        self.messageCenter = messageCenter
        self.photoLibrary = photoLibrary
        self.transcoder = transcoder
        authorizationStatus = photoLibrary.authorizationStatus
        registerPersistedBackgroundHandlers()
    }

    func configure(context: ModelContext) {
        guard modelContext == nil else { return }
        modelContext = context
        messageCenter.configure(context: context)
        normalizeInterruptedJobs()
        PocketLog.info("处理协调器配置完成，后台 handler 数量=\(registeredBackgroundIdentifiers.count)")
        if #available(iOS 26.0, *), pendingLaunchedBackgroundTask != nil {
            pendingLaunchedBackgroundTask = nil
            startProcessingIfNeeded()
        }
    }

    func requestAccessAndScan() async {
        PocketLog.info("用户触发照片授权与首次扫描")
        authorizationStatus = await photoLibrary.requestAuthorization()
        guard authorizationStatus == .authorized || authorizationStatus == .limited else {
            messageCenter.post(
                severity: .error,
                stage: String(localized: "Permissions"),
                title: String(localized: "Can't Access Photos"),
                details: String(localized: "Allow \(AppIdentity.displayName) to access your photos in Settings."),
                action: .openSettings
            )
            return
        }
        await scanForNewAssets(force: true)
    }

    func scanForNewAssets(force: Bool = false) async {
        guard !isScanning, let context = modelContext else { return }
        authorizationStatus = photoLibrary.authorizationStatus
        guard authorizationStatus == .authorized else { return }
        let scope = effectiveScanScope(force: force)
        guard force || scope.isAutomaticEnabled else { return }
        let now = Date()
        guard force || Self.shouldPerformAutomaticScan(lastScan: lastAutomaticScanDate, now: now) else {
            let remaining = max(0, Self.automaticScanCooldown - now.timeIntervalSince(lastAutomaticScanDate ?? now))
            PocketLog.debug("跳过重复自动扫描，冷却剩余约 \(Int(remaining.rounded(.up))) 秒")
            return
        }
        lastAutomaticScanDate = now
        isScanning = true
        defer { isScanning = false }
        let addedAfter = Self.automaticScanStartDate(
            lastDetection: settings.lastAutomaticDetectionDate,
            now: now
        )
        let checkpoint = settings.automaticScanCheckpoint
        let isInitialBaseline = !checkpoint.baselineEstablished
        PocketLog.info("开始自动扫描 DJI Album 继上次检测之后新增的\(settings.autoDetectionScope.title)")

        let existing = (try? context.fetch(FetchDescriptor<MediaJob>())) ?? []
        let discovery = await photoLibrary.discoverDJIAssets(
            excluding: Set(existing.map(\.sourceLocalIdentifier)),
            addedAfter: addedAfter,
            addedThrough: now,
            seenIdentifiers: checkpoint.seenIdentifiers,
            includePreviouslySeen: isInitialBaseline,
            scope: scope
        )
        var updatedCheckpoint = checkpoint
        // An unavailable or empty source album is still a valid empty baseline.
        // Future assets are then recognized by identifier, regardless of capture date.
        updatedCheckpoint.record(observedIdentifiers: discovery.observedIdentifiers)
        settings.automaticScanCheckpoint = updatedCheckpoint
        settings.lastAutomaticDetectionDate = now
        let descriptors = discovery.descriptors
        guard !descriptors.isEmpty else {
            PocketLog.info("扫描未发现新的待处理素材")
            if force {
                messageCenter.post(
                    severity: .warning,
                    stage: String(localized: "Detection"),
                    title: String(localized: "No New Media Found"),
                    details: String(localized: "DJI Album has no new media since your last scan."),
                    showsBanner: true
                )
            }
            return
        }
        handleDiscoveredDescriptors(descriptors, title: String(localized: "Recently Added Media"), context: context)
    }

    /// Automatic detection honors the configured scope; when it is off, an
    /// explicit manual scan still checks for new media across photos and videos.
    private func effectiveScanScope(force: Bool) -> AutoDetectionScope {
        let scope = settings.autoDetectionScope
        guard !scope.isAutomaticEnabled else { return scope }
        return force ? .photosAndVideos : scope
    }

    func resetDetectionAndScanRecentWeek() async {
        guard !isScanning, let context = modelContext else { return }
        authorizationStatus = photoLibrary.authorizationStatus
        guard authorizationStatus == .authorized else {
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Detection"),
                title: String(localized: "Full Photo Access Required"),
                details: String(localized: "Rescanning the last 7 days requires full access to DJI Album."),
                action: .openSettings
            )
            return
        }

        isScanning = true
        defer { isScanning = false }
        let scope = effectiveScanScope(force: true)
        PocketLog.info("用户从设置重置检测，扫描 DJI Album 最近 7 天未处理\(scope.title)")
        let existing = (try? context.fetch(FetchDescriptor<MediaJob>())) ?? []
        let discovery = await photoLibrary.discoverDJIAssets(
            excluding: Set(existing.map(\.sourceLocalIdentifier)),
            window: .recentSevenDays,
            addedThrough: Date(),
            recordObservedIdentifiers: false,
            scope: scope
        )
        let descriptors = discovery.descriptors
        recordPresentedForDetection(descriptors)
        guard !descriptors.isEmpty else {
            PocketLog.info("重置检测完成，最近 7 天没有未处理\(scope.title)")
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Detection"),
                title: String(localized: "No New Media Found"),
                details: String(localized: "No undetected \(scope.title) in DJI Album from the last 7 days."),
                showsBanner: true
            )
            return
        }

        handleDiscoveredDescriptors(descriptors, title: String(localized: "Media from the Last 7 Days"), context: context)
    }

    /// A reset scan is an explicit recovery action. Persist only the IDs shown
    /// in its preview, so skipping them is respected without consuming older
    /// assets outside the requested seven-day window.
    private func recordPresentedForDetection(_ descriptors: [MediaAssetDescriptor]) {
        guard !descriptors.isEmpty else { return }
        var checkpoint = settings.automaticScanCheckpoint
        checkpoint.record(observedIdentifiers: Set(descriptors.map(\.id)))
        settings.automaticScanCheckpoint = checkpoint
    }

    func confirmInitialBatch() {
        guard let context = modelContext else { return }
        PocketLog.info("用户确认开始转换，数量=\(pendingInitialDescriptors.count)")
        enqueue(
            pendingInitialDescriptors,
            context: context,
            allowingReconversion: pendingPreviouslyProcessedIdentifiers
        )
        pendingInitialDescriptors = []
        pendingScanTitle = String(localized: "Recently Added Media")
        pendingNonDJICount = 0
        pendingPreviouslyProcessedIdentifiers = []
        showsInitialPreview = false
        settings.completedInitialScan = true
        isQueuePaused = false
        startProcessingIfNeeded()
    }

    func completeInitialScanWithoutProcessing() {
        pendingInitialDescriptors = []
        pendingScanTitle = String(localized: "Recently Added Media")
        pendingNonDJICount = 0
        pendingPreviouslyProcessedIdentifiers = []
        showsInitialPreview = false
        settings.completedInitialScan = true
    }

    func importPickedIdentifiers(_ identifiers: [String]) {
        guard modelContext != nil else { return }
        PocketLog.info("用户手动选择素材，identifier 数量=\(identifiers.count)")
        importResolvedSelection(photoLibrary.resolveSelection(identifiers))
    }

    func importResolvedSelection(_ resolution: AssetSelectionResolution) {
        guard let context = modelContext else { return }
        let existing = (try? context.fetch(FetchDescriptor<MediaJob>())) ?? []
        let queuedIDs = Set(existing.filter { $0.state.isInProcessingQueue }.map(\.sourceLocalIdentifier))
        let historyIDs = Set(existing.filter { !$0.state.isInProcessingQueue }.map(\.sourceLocalIdentifier))
        let alreadyQueuedCount = resolution.descriptors.filter { queuedIDs.contains($0.id) }.count
        let descriptors = resolution.descriptors.filter { !queuedIDs.contains($0.id) }
        let previouslyProcessedIDs = historyIDs.intersection(descriptors.map(\.id))

        if resolution.outputCount > 0 || resolution.unsupportedCount > 0 || alreadyQueuedCount > 0 {
            var reasons: [String] = []
            if alreadyQueuedCount > 0 { reasons.append(String(localized: "\(alreadyQueuedCount) already in queue")) }
            if resolution.outputCount > 0 { reasons.append(String(localized: "\(resolution.outputCount) are \(AppIdentity.displayName) outputs")) }
            if resolution.unsupportedCount > 0 {
                reasons.append(String(localized: "\(resolution.unsupportedCount) couldn't be read"))
                if photoLibrary.authorizationStatus == .limited {
                    reasons.append(String(localized: "Use Manage Allowed Photos on the Convert screen to allow these items, then select them again."))
                }
            }
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Select Media"),
                title: String(localized: "Some Media Skipped"),
                details: ListFormatter.localizedString(byJoining: reasons),
                showsBanner: true
            )
        }

        guard !descriptors.isEmpty else {
            if resolution.outputCount == 0, resolution.unsupportedCount == 0, alreadyQueuedCount == 0 {
                messageCenter.post(
                    severity: .warning,
                    stage: String(localized: "Select Media"),
                    title: String(localized: "Nothing to Convert"),
                    details: String(localized: "The selected items can't be read as photos, videos, or Live Photos.")
                )
            }
            PocketLog.warning("手动选择没有新增可处理素材")
            return
        }

        let nonDJICount = descriptors.filter { $0.source == .other }.count
        if nonDJICount > 0 {
            PocketLog.info("手动选择包含非 DJI/Pocket 素材，数量=\(nonDJICount)，强制等待确认")
        }
        handleDiscoveredDescriptors(
            descriptors,
            title: String(localized: "Review Selected Media"),
            context: context,
            requiresConfirmation: nonDJICount > 0 || !previouslyProcessedIDs.isEmpty,
            previouslyProcessedIdentifiers: previouslyProcessedIDs
        )
    }

    func importPickedItems(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty, !isImportingSelection else { return }
        isImportingSelection = true
        defer { isImportingSelection = false }
        PocketLog.info("开始解析 PhotosPicker 素材，数量=\(items.count)")

        let resolution = await photoLibrary.resolvePickerItems(items)
        if resolution.unresolvedCount > 0 {
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Select Media"),
                title: String(localized: "Some Media Couldn't Be Read"),
                details: photoLibrary.authorizationStatus == .limited
                    ? String(localized: "Use Manage Allowed Photos on the Convert screen to allow these items, then select them again.")
                    : String(localized: "Some selected items couldn't be read. Make sure the originals are available in Photos, then select them again."),
                showsBanner: true
            )
        }
        guard !resolution.identifiers.isEmpty else {
            if resolution.unresolvedCount == 0 {
                messageCenter.post(
                    severity: .warning,
                    stage: String(localized: "Select Media"),
                    title: String(localized: "Nothing to Convert"),
                    details: String(localized: "The system picker didn't return any readable photos, videos, or Live Photos.")
                )
            }
            return
        }
        importPickedIdentifiers(resolution.identifiers)
    }

    func startProcessingIfNeeded() {
        guard processingTask == nil else {
            PocketLog.debug("处理队列已在运行，忽略重复启动")
            return
        }
        var runnable = MediaJob.runnableQueue
        runnable.fetchLimit = 1
        guard let context = modelContext, (try? context.fetch(runnable).isEmpty) == false else {
            PocketLog.debug("没有可执行的队列任务")
            return
        }
        isQueuePaused = false
        PocketLog.info("启动串行处理队列")
        processingTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    func applicationWillResignActive() {
        guard isProcessing else { return }
        if #available(iOS 26.0, *) {
            PocketLog.info("App 即将进入后台，自动启用持续后台任务")
            submitContinuedProcessingTask()
        } else {
            PocketLog.info("当前系统不支持持续后台压缩；返回 App 后可继续处理")
        }
    }

    /// Only a real background transition abandons a pending high-frame-rate
    /// confirmation. Transient inactive phases (notification shade, app switcher,
    /// a system alert) must not cancel work the user is waiting on.
    func applicationDidEnterBackground() {
        guard isProcessing, experimentalVideoConfirmation != nil else { return }
        PocketLog.info("App 已进入后台，取消等待中的高帧率实验性确认")
        declineExperimentalVideoConversion()
    }

    func pauseProcessing() {
        PocketLog.warning("用户请求暂停处理")
        isQueuePaused = true
        if experimentalVideoConfirmation != nil {
            declineExperimentalVideoConversion()
        }
        processingTask?.cancel()
    }

    func startQueuedJobs() {
        PocketLog.info("用户手动开始或继续处理队列")
        isQueuePaused = false
        startProcessingIfNeeded()
    }

    func resetJob(jobIdentifier: String) {
        guard let job = job(with: jobIdentifier), !job.state.isActive else { return }
        PocketLog.info("重置队列素材：\(job.originalFilename)")
        job.state = .queued
        job.progress = 0
        job.errorDetails = nil
        job.completedAt = nil
        try? modelContext?.save()
    }

    func canClearPendingQueue(_ pending: [MediaJob]) -> Bool {
        !isQueuePaused && !pending.isEmpty && pending.allSatisfy { $0.state == .queued }
    }

    func resetPendingJobs() {
        // Cancellation must finish before jobs or their working files can be removed.
        guard processingTask == nil, !isProcessing, !isScanning, !isImportingSelection,
              let context = modelContext else { return }
        let resettable = (try? context.fetch(MediaJob.processingQueue)) ?? []
        guard !resettable.isEmpty,
              resettable.allSatisfy({ [.queued, .paused, .failed].contains($0.state) }) else { return }

        if canClearPendingQueue(resettable) {
            let identifiers = resettable.map(\.sourceLocalIdentifier)
            for job in resettable { context.delete(job) }
            try? context.save()
            for identifier in identifiers {
                photoLibrary.cleanupTemporaryFiles(for: identifier)
                confirmedExperimentalVideoIdentifiers.remove(identifier)
            }
            PocketLog.info("清空待处理队列，数量=\(identifiers.count)")
            return
        }

        for job in resettable {
            job.state = .queued
            job.progress = 0
            job.errorDetails = nil
            job.completedAt = nil
        }
        isQueuePaused = false
        try? context.save()
        PocketLog.info("重置处理队列，数量=\(resettable.count)")
    }

    func removeJob(jobIdentifier: String) {
        guard let context = modelContext, let job = job(with: jobIdentifier) else { return }
        PocketLog.info("将素材移出队列：\(job.originalFilename)")
        if currentJobIdentifier == jobIdentifier, isProcessing {
            pendingRemovalIdentifier = jobIdentifier
            isQueuePaused = true
            processingTask?.cancel()
            return
        }
        removeInactiveJob(job, context: context)
    }

    private func removeInactiveJob(_ job: MediaJob, context: ModelContext) {
        do {
            try context.save()
        } catch {
            reportRemovalFailure(job, error: error)
            return
        }
        if let error = photoLibrary.cleanupTemporaryFiles(for: job.sourceLocalIdentifier) {
            reportRemovalFailure(job, error: error)
            return
        }
        context.delete(job)
        do {
            try context.save()
        } catch {
            context.rollback()
            reportRemovalFailure(job, error: error)
        }
    }

    private func reportRemovalFailure(_ job: MediaJob, error: Error) {
        messageCenter.post(
            severity: .error,
            jobIdentifier: job.sourceLocalIdentifier,
            stage: String(localized: "Remove"),
            title: String(localized: "Couldn't Remove Record"),
            details: String(localized: "The record for \(job.originalFilename) was kept. Try removing it again. Photos and videos in your library were not deleted.") + "\n" + error.localizedDescription,
            errorCode: "record_removal_failed"
        )
    }

    func clearHistory() {
        guard let context = modelContext else { return }
        let historyJobs: [MediaJob]
        do {
            // Commit other pending changes before a possible deletion rollback.
            try context.save()
            historyJobs = try context.fetch(FetchDescriptor<MediaJob>()).filter { $0.state.isHistoryRecord }
        } catch {
            reportHistorySaveFailure(error)
            return
        }

        var cleanupFailures: [(identifier: String, filename: String, error: Error)] = []
        for job in historyJobs {
            if let error = photoLibrary.cleanupTemporaryFiles(for: job.sourceLocalIdentifier) {
                // Keep the record so the user can retry clearing its temporary files.
                cleanupFailures.append((job.sourceLocalIdentifier, job.originalFilename, error))
            } else {
                context.delete(job)
            }
        }
        do {
            try context.save()
            PocketLog.info("清空历史记录，成功数量=\(historyJobs.count - cleanupFailures.count)")
        } catch {
            context.rollback()
            reportHistorySaveFailure(error)
        }
        for failure in cleanupFailures {
            messageCenter.post(
                severity: .error,
                jobIdentifier: failure.identifier,
                stage: String(localized: "Clear History"),
                title: String(localized: "Couldn't Clean Up Temporary Files"),
                details: String(localized: "The history record for \(failure.filename) was kept. Try clearing history again. Photos and videos in your library were not deleted.") + "\n" + failure.error.localizedDescription,
                errorCode: "history_temp_cleanup_failed"
            )
        }
    }

    private func reportHistorySaveFailure(_ error: Error) {
        PocketLog.error("清空历史记录时数据库操作失败：\(error.localizedDescription)")
        messageCenter.post(
            severity: .error,
            stage: String(localized: "Clear History"),
            title: String(localized: "Couldn't Clear History"),
            details: String(localized: "History changes couldn't be saved. Try again later. Photos and videos in your library were not deleted.") + "\n" + error.localizedDescription,
            errorCode: "history_database_failed"
        )
    }

    func retry(jobIdentifier: String) {
        guard let job = job(with: jobIdentifier) else { return }
        PocketLog.info("重新处理素材：\(job.originalFilename)")
        job.errorDetails = nil
        job.state = .queued
        job.progress = 0
        try? modelContext?.save()
        if settings.autoConvert { startProcessingIfNeeded() }
    }

    var readyToDeleteCount: Int {
        guard let modelContext else { return 0 }
        return (try? modelContext.fetchCount(MediaJob.readyToDeleteJobs)) ?? 0
    }

    func requestDeleteConfirmation() {
        guard readyToDeleteCount > 0 else { return }
        deleteConfirmationRequestID = UUID()
    }

    func keepReadyOriginals() {
        guard let context = modelContext else { return }
        let candidates = (try? context.fetch(MediaJob.readyToDeleteJobs)) ?? []
        guard !candidates.isEmpty else { return }
        let previousUpdateDates = candidates.map(\.updatedAt)
        for job in candidates {
            // Retain the record so future scans and imports still recognize the processed source.
            job.state = .completed
        }
        do {
            try context.save()
            deleteConfirmationRequestID = nil
            PocketLog.info("用户选择保留原片，已完成处理数量=\(candidates.count)")
        } catch {
            for (job, updatedAt) in zip(candidates, previousUpdateDates) {
                job.state = .readyToDelete
                job.updatedAt = updatedAt
            }
            messageCenter.post(
                severity: .error,
                stage: String(localized: "Keep Originals"),
                title: String(localized: "Couldn't Save Your Choice to Keep Originals"),
                details: error.localizedDescription
            )
        }
    }

    func confirmExperimentalVideoConversion() {
        guard let confirmation = experimentalVideoConfirmation else { return }
        confirmedExperimentalVideoIdentifiers.insert(confirmation.id)
        experimentalVideoConfirmation = nil
        experimentalConfirmationContinuation?.resume(returning: true)
        experimentalConfirmationContinuation = nil
    }

    func declineExperimentalVideoConversion() {
        experimentalVideoConfirmation = nil
        experimentalConfirmationContinuation?.resume(returning: false)
        experimentalConfirmationContinuation = nil
    }

    nonisolated static func shouldPerformAutomaticScan(lastScan: Date?, now: Date) -> Bool {
        guard let lastScan else { return true }
        return now.timeIntervalSince(lastScan) >= automaticScanCooldown
    }

    nonisolated static func automaticScanStartDate(
        lastDetection: Date?,
        now: Date,
        calendar: Calendar = .current
    ) -> Date {
        lastDetection ?? calendar.startOfDay(for: now)
    }

    func deleteReadyOriginals() async {
        guard let context = modelContext else { return }
        let candidates = (try? context.fetch(MediaJob.readyToDeleteJobs)) ?? []
        guard !candidates.isEmpty else { return }

        var deletable: [MediaJob] = []
        for job in candidates {
            guard let outputIdentifier = job.outputLocalIdentifier else {
                markOutputValidationFailure(job, details: String(localized: "The compressed output has no photo library identifier. Convert again before deleting the original."))
                continue
            }
            do {
                try photoLibrary.validateSavedOutput(identifier: outputIdentifier, kind: job.mediaKind)
                deletable.append(job)
            } catch {
                markOutputValidationFailure(job, details: error.localizedDescription)
            }
        }
        try? modelContext?.save()
        guard !deletable.isEmpty else { return }

        do {
            try await photoLibrary.deleteAssets(with: deletable.map(\.sourceLocalIdentifier))
            for job in deletable {
                job.state = .completed
                job.completedAt = .now
            }
            try? modelContext?.save()
        } catch {
            messageCenter.post(
                severity: .error,
                stage: String(localized: "Delete"),
                title: String(localized: "Couldn't Delete Originals"),
                details: error.localizedDescription
            )
        }
    }

    private func markOutputValidationFailure(_ job: MediaJob, details: String) {
        job.state = .failed
        job.retryCount += 1
        job.errorDetails = details
        messageCenter.post(
            severity: .error,
            jobIdentifier: job.sourceLocalIdentifier,
            stage: String(localized: "Delete"),
            title: String(localized: "Kept the original for \(job.originalFilename)"),
            details: String(localized: "Couldn't confirm the compressed output still exists or is paired before deleting. \(details)"),
            action: .retry
        )
        PocketLog.warning("删除前输出复核未通过，已保留原片，类型=\(job.mediaKind.rawValue)")
    }

    private func processQueue() async {
        guard let context = modelContext else {
            processingTask = nil
            return
        }
        isProcessing = true
        defer {
            isProcessing = false
            currentFilename = nil
            overallProgress = 0
            processingTask = nil
            currentJobIdentifier = nil
            resetBackgroundQueueState()
        }

        let candidateIdentifiers = ((try? context.fetch(MediaJob.runnableQueue)) ?? []).map(\.sourceLocalIdentifier)
        var processedJobs: [MediaJob] = []
        var wasInterrupted = false
        var deferredExperimentalCount = 0
        PocketLog.info("队列开始执行，任务数量=\(candidateIdentifiers.count)")
        beginBackgroundQueue(candidateIdentifiers)

        for (index, jobIdentifier) in candidateIdentifiers.enumerated() {
            guard let job = job(with: jobIdentifier) else { continue }
            if Task.isCancelled {
                wasInterrupted = true
                if job.state.isActive { job.state = .paused }
                try? context.save()
                break
            }
            currentFilename = job.originalFilename
            currentJobIdentifier = jobIdentifier
            let totalCount = candidateIdentifiers.count
            processedJobs.append(job)
            // PhotoKit and AVFoundation can report faster than the UI can draw.
            // Each attempt owns its stream, so late updates cannot reach a retried job.
            let (updates, progress) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let progressTask = Task { @MainActor in
                for await value in updates {
                    guard !Task.isCancelled else { return }
                    updateProgress(for: job, value: value, index: index, total: totalCount)
                }
            }
            defer {
                progress.finish()
                progressTask.cancel()
                currentJobIdentifier = nil
            }
            let jobStartedAt = Date()
            PocketLog.info("开始任务 \(index + 1)/\(totalCount)：\(job.originalFilename)")
            do {
                guard let descriptor = photoLibrary.descriptors(for: [job.sourceLocalIdentifier]).first else {
                    throw PipelineError.resourceMissing(job.originalFilename)
                }
                job.state = .downloading
                PocketLog.debug("任务阶段[下载]：\(job.originalFilename)")
                job.progress = 0
                try? context.save()
                updateBackgroundTitle(total: candidateIdentifiers.count, filename: job.originalFilename, subtitle: String(localized: "Fetching original from iCloud"))

                let downloadStartedAt = Date()
                let downloaded = try await photoLibrary.download(descriptor) { value in
                    progress.yield(value * 0.18)
                }
                PocketLog.performance("下载", durationMilliseconds: Self.elapsedMilliseconds(since: downloadStartedAt))
                try Task.checkCancellation()

                if let profile = try await transcoder.videoEncodingProfile(
                    for: downloaded,
                    quality: settings.videoQuality
                ), let frameRateMode = profile.experimentalFrameRate,
                   !confirmedExperimentalVideoIdentifiers.contains(jobIdentifier) {
                    let shouldContinue = await requestExperimentalVideoConfirmation(
                        job: job,
                        frameRateMode: frameRateMode,
                        targetBitrate: profile.targetBitrate
                    )
                    if !shouldContinue {
                        PocketLog.info("用户暂不进行 4K\(frameRateMode) 实验性转换：\(job.originalFilename)")
                        job.state = .paused
                        job.errorDetails = String(localized: "4K\(frameRateMode) high-frame-rate conversion is experimental. Start again and confirm to proceed.")
                        try? context.save()
                        photoLibrary.cleanupTemporaryFiles(for: jobIdentifier)
                        deferredExperimentalCount += 1
                        continue
                    }
                }

                job.state = .transcoding
                PocketLog.debug("任务阶段[转码]：\(job.originalFilename)")
                updateBackgroundTitle(total: candidateIdentifiers.count, filename: job.originalFilename, subtitle: String(localized: "Compressing"))

                let transcodeStartedAt = Date()
                let result = try await transcoder.transcode(
                    downloaded,
                    videoQuality: settings.videoQuality,
                    photoQuality: settings.photoQuality,
                    liveResolution: settings.liveResolution
                ) { value in
                    progress.yield(0.18 + value * 0.67)
                }
                PocketLog.performance("转码与校验", durationMilliseconds: Self.elapsedMilliseconds(since: transcodeStartedAt))

                try Task.checkCancellation()
                job.state = .validating
                PocketLog.debug("任务阶段[校验]：\(job.originalFilename)")
                job.progress = 0.9
                let filenames = makeFilenames(for: job)
                job.state = .saving
                PocketLog.debug("任务阶段[保存]：\(job.originalFilename)，输出名称=\(filenames.primary)")
                updateBackgroundTitle(total: candidateIdentifiers.count, filename: job.originalFilename, subtitle: String(localized: "Saving to Photos"))
                try Task.checkCancellation()
                let saveStartedAt = Date()
                let outputID = try await photoLibrary.save(result: result, downloaded: downloaded, filenames: filenames)
                PocketLog.performance("PhotoKit保存", durationMilliseconds: Self.elapsedMilliseconds(since: saveStartedAt))

                job.outputLocalIdentifier = outputID
                job.outputFilename = filenames.primary
                job.originalBytes = result.originalBytes
                job.outputBytes = result.outputBytes
                job.progress = 1
                job.completedAt = .now
                job.state = settings.deleteOriginals ? .readyToDelete : .completed
                try context.save()
                photoLibrary.cleanupTemporaryFiles(for: job.sourceLocalIdentifier)
                PocketLog.performance(
                    "任务总耗时",
                    durationMilliseconds: Self.elapsedMilliseconds(since: jobStartedAt),
                    originalBytes: result.originalBytes,
                    outputBytes: result.outputBytes,
                    bytesSaved: result.bytesSaved
                )

                for warning in result.warnings {
                    messageCenter.post(
                        severity: .warning,
                        jobIdentifier: job.sourceLocalIdentifier,
                        stage: String(localized: "Metadata"),
                        title: String(localized: "Some Private Metadata Not Copied"),
                        details: warning,
                        showsBanner: false
                    )
                }
                updateProgress(for: job, value: 1, index: index, total: totalCount)
            } catch is CancellationError {
                wasInterrupted = true
                if pendingRemovalIdentifier == jobIdentifier {
                    PocketLog.info("当前素材取消并移出队列：\(job.originalFilename)")
                    job.state = .paused
                    pendingRemovalIdentifier = nil
                    removeInactiveJob(job, context: context)
                    break
                } else {
                    PocketLog.warning("任务取消并暂停：\(job.originalFilename)")
                    job.state = .paused
                    job.errorDetails = PipelineError.cancelled.localizedDescription
                }
                try? context.save()
                photoLibrary.cleanupTemporaryFiles(for: jobIdentifier)
                break
            } catch PipelineError.noSavings {
                PocketLog.info("任务跳过（无空间收益）：\(job.originalFilename)")
                job.state = .skipped
                job.progress = 1
                job.completedAt = .now
                job.errorDetails = PipelineError.noSavings.localizedDescription
                try? context.save()
                photoLibrary.cleanupTemporaryFiles(for: job.sourceLocalIdentifier)
                messageCenter.post(
                    severity: .warning,
                    jobIdentifier: job.sourceLocalIdentifier,
                    stage: String(localized: "Compress"),
                    title: String(localized: "Skipped \(job.originalFilename)"),
                    details: String(localized: "The output wasn't smaller than the original, so no copy was saved."),
                    showsBanner: false
                )
            } catch {
                let failedStage = job.state.title
                PocketLog.error("任务失败：\(job.originalFilename)，阶段=\(failedStage)，错误=\(error.localizedDescription)")
                job.state = .failed
                job.retryCount += 1
                job.errorDetails = error.localizedDescription
                try? context.save()
                photoLibrary.cleanupTemporaryFiles(for: job.sourceLocalIdentifier)
                messageCenter.post(
                    severity: .error,
                    jobIdentifier: job.sourceLocalIdentifier,
                    stage: failedStage,
                    title: String(localized: "\(job.originalFilename) failed to process"),
                    details: error.localizedDescription,
                    errorCode: String(describing: type(of: error)),
                    action: .retry
                )
            }
        }

        let isIncomplete = wasInterrupted || deferredExperimentalCount > 0
        let (completedCount, failedCount) = Self.outcomeCounts(for: processedJobs)
        let success = !isIncomplete && failedCount == 0
        if isIncomplete { isQueuePaused = true }
        PocketLog.info("队列执行结束，success=\(success)，实验性跳过=\(deferredExperimentalCount)，已完成=\(completedCount)，失败=\(failedCount)")
        let finalTitle = isIncomplete ? String(localized: "Compression Paused") : (success ? String(localized: "Compression Complete") : String(localized: "Some Media Failed"))
        let finalSubtitle = isIncomplete ? String(localized: "Open the app to continue") : (success ? String(localized: "Results saved to the \(PhotoLibraryService.albumName) album") : String(localized: "Open the app to view Notifications"))
        await completeBackgroundProcessing(
            title: finalTitle,
            subtitle: finalSubtitle,
            completedCount: completedCount,
            failedCount: failedCount,
            didFinish: !isIncomplete,
            success: success
        )
    }

    static func outcomeCounts(for jobs: [MediaJob]) -> (completed: Int, failed: Int) {
        var completed = 0
        var failed = 0
        // A user may have cleared a finished record while the next item was running.
        for job in jobs where job.modelContext != nil && !job.isDeleted {
            switch job.state {
            case .completed, .readyToDelete: completed += 1
            case .failed: failed += 1
            default: break
            }
        }
        return (completed, failed)
    }

    private func updateProgress(for job: MediaJob, value: Double, index: Int, total: Int) {
        guard value.isFinite, total > 0 else { return }
        let fraction = min(max(value, 0), 1)
        guard fraction >= job.progress else { return }
        if fraction != job.progress { job.progress = fraction }
        let overall = (Double(index) + fraction) / Double(total)
        guard overall != overallProgress else { return }
        overallProgress = overall
        setBackgroundProgress(overall, total: total)
    }

    private func handleDiscoveredDescriptors(
        _ descriptors: [MediaAssetDescriptor],
        title: String,
        context: ModelContext,
        requiresConfirmation: Bool = false,
        previouslyProcessedIdentifiers: Set<String> = []
    ) {
        let nonDJICount = descriptors.filter { $0.source == .other }.count
        if settings.autoConvert, !requiresConfirmation {
            PocketLog.info("自动转换已开启，素材直接加入队列，数量=\(descriptors.count)")
            enqueue(descriptors, context: context)
            startProcessingIfNeeded()
        } else {
            PocketLog.info("扫描完成，等待用户开始转换，数量=\(descriptors.count)")
            pendingScanTitle = title
            pendingNonDJICount = nonDJICount
            pendingPreviouslyProcessedIdentifiers = previouslyProcessedIdentifiers
            pendingInitialDescriptors = descriptors
            showsInitialPreview = true
        }
    }

    private func requestExperimentalVideoConfirmation(
        job: MediaJob,
        frameRateMode: Int,
        targetBitrate: Double
    ) async -> Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        experimentalVideoConfirmation = ExperimentalVideoConfirmation(
            id: job.sourceLocalIdentifier,
            filename: job.originalFilename,
            frameRateMode: frameRateMode,
            targetBitrate: targetBitrate
        )
        return await withCheckedContinuation { continuation in
            experimentalConfirmationContinuation = continuation
        }
    }

    private func enqueue(
        _ descriptors: [MediaAssetDescriptor],
        context: ModelContext,
        allowingReconversion identifiers: Set<String> = []
    ) {
        var existingJobs = Dictionary(uniqueKeysWithValues: allJobs().map { ($0.sourceLocalIdentifier, $0) })
        for descriptor in descriptors {
            if let job = existingJobs[descriptor.id] {
                // A source has one persistent record. Only explicitly confirmed
                // history selections may reuse it; scans never requeue history.
                guard identifiers.contains(descriptor.id), !job.state.isInProcessingQueue else { continue }
                job.state = .queued
                job.progress = 0
                job.errorDetails = nil
                job.completedAt = nil
                job.outputLocalIdentifier = nil
                job.outputFilename = nil
                job.outputBytes = 0
                job.originalFilename = descriptor.originalFilename
                job.originalBytes = descriptor.estimatedBytes
                job.mediaKind = descriptor.kind
                job.retryCount = 0
                confirmedExperimentalVideoIdentifiers.remove(descriptor.id)
            } else {
                let job = MediaJob(descriptor: descriptor, state: .queued)
                context.insert(job)
                existingJobs[descriptor.id] = job
            }
        }
        try? context.save()
    }

    private func makeFilenames(for job: MediaJob) -> (primary: String, paired: String?) {
        let stem = FilenameGenerator.stem(
            originalFilename: job.originalFilename,
            kind: job.mediaKind,
            rule: settings.filenameRule,
            suffix: settings.filenameSuffix,
            template: settings.filenameTemplate,
            counter: settings.automaticCounter,
            date: .now
        )
        settings.automaticCounter += 1
        let used = Set(allJobs().compactMap(\.outputFilename))
        var candidate = stem
        var index = 2
        while used.contains(FilenameGenerator.filenames(stem: candidate, kind: job.mediaKind).primary) {
            candidate = "\(stem)_\(index)"
            index += 1
        }
        return FilenameGenerator.filenames(stem: candidate, kind: job.mediaKind)
    }

    private func normalizeInterruptedJobs() {
        guard let context = modelContext else { return }
        var normalized = false
        for job in allJobs() where job.state.isActive {
            job.state = .paused
            normalized = true
        }
        if normalized { isQueuePaused = true }
        try? context.save()
    }

    private func allJobs() -> [MediaJob] {
        guard let context = modelContext else { return [] }
        return (try? context.fetch(FetchDescriptor<MediaJob>())) ?? []
    }

    private func job(with identifier: String) -> MediaJob? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<MediaJob>(
            predicate: #Predicate { $0.sourceLocalIdentifier == identifier }
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func registerPersistedBackgroundHandlers() {
        guard #available(iOS 26.0, *) else {
            UserDefaults.standard.removeObject(forKey: Self.persistedBackgroundIdentifiersKey)
            return
        }
        let identifiers = UserDefaults.standard.stringArray(forKey: Self.persistedBackgroundIdentifiersKey) ?? []
        if !identifiers.isEmpty {
            PocketLog.info("恢复后台任务 handler，数量=\(identifiers.count)")
        }
        var restored: [String] = []
        for identifier in identifiers {
            if registerBackgroundHandler(for: identifier) {
                restored.append(identifier)
            } else {
                forgetBackgroundIdentifier(identifier)
            }
        }
        if let activeIdentifier = restored.last {
            submittedBackgroundIdentifier = activeIdentifier
            for staleIdentifier in restored.dropLast() {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: staleIdentifier)
                forgetBackgroundIdentifier(staleIdentifier)
                PocketLog.warning("清理重复的后台请求：\(staleIdentifier)")
            }
        }
    }

    @discardableResult
    @available(iOS 26.0, *)
    private func registerBackgroundHandler(for identifier: String) -> Bool {
        if registeredBackgroundIdentifiers.contains(identifier) { return true }
        let didRegister = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { [weak self] task in
            guard let continued = task as? BGContinuedProcessingTask else {
                PocketLog.error("后台 handler 收到非持续处理任务：\(task.identifier)")
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                guard let self else {
                    continued.setTaskCompleted(success: false)
                    return
                }
                self.handleBackgroundLaunch(continued)
            }
        }
        if didRegister {
            registeredBackgroundIdentifiers.insert(identifier)
            PocketLog.info("已注册持续后台任务 handler：\(identifier)")
        } else {
            PocketLog.error("持续后台任务 handler 注册失败：\(identifier)，请检查 Info.plist 通配标识")
        }
        return didRegister
    }

    @available(iOS 26.0, *)
    private func handleBackgroundLaunch(_ task: BGContinuedProcessingTask) {
        PocketLog.info("系统启动持续后台任务：\(task.identifier)")
        backgroundTask = task
        submittedBackgroundIdentifier = task.identifier
        task.expirationHandler = { [weak self] in
            PocketLog.warning("持续后台任务即将过期：\(task.identifier)")
            Task { @MainActor in
                self?.pauseProcessing()
            }
        }
        resyncBackgroundTask(task)
        guard modelContext != nil else {
            PocketLog.debug("后台任务等待 SwiftData 配置完成：\(task.identifier)")
            pendingLaunchedBackgroundTask = task
            return
        }
        startProcessingIfNeeded()
    }

    @available(iOS 26.0, *)
    private func submitContinuedProcessingTask() {
        let pendingCount = allJobs().filter { $0.state.isActive || $0.state == .paused }.count
        guard pendingCount > 0 else { return }
        guard submittedBackgroundIdentifier == nil, backgroundTask == nil else {
            PocketLog.debug("已有持续后台任务，忽略重复提交")
            return
        }

        let identifier = String(Self.backgroundTaskPattern.dropLast()) + UUID().uuidString
        guard registerBackgroundHandler(for: identifier) else {
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Background Task"),
                title: String(localized: "Couldn't Register Background Processing"),
                details: String(localized: "The background task identifier isn't permitted. Keep \(AppIdentity.displayName) in the foreground."),
                showsBanner: true
            )
            return
        }
        persistBackgroundIdentifier(identifier)
        submittedBackgroundIdentifier = identifier
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: String(localized: "Compressing \(pendingCount) items"),
            subtitle: String(localized: "Getting ready")
        )
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
            PocketLog.info("持续后台任务提交成功：\(identifier)，任务数量=\(pendingCount)")
        } catch {
            PocketLog.warning("持续后台任务提交失败：\(identifier)，错误=\(error.localizedDescription)")
            submittedBackgroundIdentifier = nil
            forgetBackgroundIdentifier(identifier)
            messageCenter.post(
                severity: .warning,
                stage: String(localized: "Background Task"),
                title: String(localized: "Can't Continue in Background"),
                details: String(localized: "Keep \(AppIdentity.displayName) in the foreground.\n\(error.localizedDescription)"),
                showsBanner: true
            )
        }
    }

    @available(iOS 26.0, *)
    private func finishBackgroundRequest() {
        guard let identifier = backgroundTask?.identifier ?? submittedBackgroundIdentifier else { return }
        if backgroundTask == nil {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            PocketLog.debug("前台队列先完成，取消尚未启动的后台请求：\(identifier)")
        }
        forgetBackgroundIdentifier(identifier)
        submittedBackgroundIdentifier = nil
        pendingLaunchedBackgroundTask = nil
    }

    private func persistBackgroundIdentifier(_ identifier: String) {
        var identifiers = Set(UserDefaults.standard.stringArray(forKey: Self.persistedBackgroundIdentifiersKey) ?? [])
        identifiers.insert(identifier)
        UserDefaults.standard.set(identifiers.sorted(), forKey: Self.persistedBackgroundIdentifiersKey)
    }

    private func forgetBackgroundIdentifier(_ identifier: String) {
        var identifiers = Set(UserDefaults.standard.stringArray(forKey: Self.persistedBackgroundIdentifiersKey) ?? [])
        identifiers.remove(identifier)
        UserDefaults.standard.set(identifiers.sorted(), forKey: Self.persistedBackgroundIdentifiersKey)
    }

    private func updateBackgroundTitle(total: Int, filename: String, subtitle: String) {
        if #available(iOS 26.0, *) {
            // Lock-screen task text is visible outside the app; keep user media
            // names out of it while retaining queue progress information.
            let title = String(localized: "Compressing \(total) items")
            backgroundTitle = title
            backgroundSubtitle = subtitle
            backgroundTask?.updateTitle(title, subtitle: subtitle)
        }
    }

    @available(iOS 26.0, *)
    private var backgroundTask: BGContinuedProcessingTask? {
        get { backgroundTaskStorage as? BGContinuedProcessingTask }
        set { backgroundTaskStorage = newValue }
    }

    @available(iOS 26.0, *)
    private var pendingLaunchedBackgroundTask: BGContinuedProcessingTask? {
        get { pendingLaunchedBackgroundTaskStorage as? BGContinuedProcessingTask }
        set { pendingLaunchedBackgroundTaskStorage = newValue }
    }

    /// A queue started in the foreground keeps running after the system delivers
    /// the continued processing task, so that task would otherwise report no
    /// progress at all. The scheduler expires tasks that appear stalled.
    @available(iOS 26.0, *)
    private func resyncBackgroundTask(_ task: BGContinuedProcessingTask) {
        let total = backgroundQueueIdentifiers.count
        guard total > 0 else { return }
        if let backgroundTitle {
            task.updateTitle(backgroundTitle, subtitle: backgroundSubtitle ?? String(localized: "Compressing"))
        }
        let units = Self.backgroundProgressUnits(total)
        task.progress.totalUnitCount = Int64(units)
        task.progress.completedUnitCount = Int64(min(max(overallProgress, 0), 1) * Double(units))
        PocketLog.debug("已为下发的持续后台任务回填进度：总数=\(total)，比例=\(String(format: "%.2f", overallProgress))")
    }

    private func beginBackgroundQueue(_ identifiers: [String]) {
        backgroundQueueIdentifiers = identifiers
        setBackgroundProgressTotal(identifiers.count)
    }

    private func resetBackgroundQueueState() {
        backgroundQueueIdentifiers = []
        backgroundTitle = nil
        backgroundSubtitle = nil
    }

    private func setBackgroundProgressTotal(_ total: Int) {
        if #available(iOS 26.0, *) {
            backgroundTask?.progress.totalUnitCount = Int64(Self.backgroundProgressUnits(total))
        }
    }

    private func setBackgroundProgress(_ value: Double, total: Int) {
        if #available(iOS 26.0, *) {
            backgroundTask?.progress.completedUnitCount = Int64(min(max(value, 0), 1) * Double(Self.backgroundProgressUnits(total)))
        }
    }

    private func completeBackgroundProcessing(
        title: String,
        subtitle: String,
        completedCount: Int,
        failedCount: Int,
        didFinish: Bool,
        success: Bool
    ) async {
        guard #available(iOS 26.0, *) else { return }
        let activeBackgroundTask = backgroundTask
        activeBackgroundTask?.updateTitle(title, subtitle: subtitle)
        // During conversion, BGContinuedProcessingTask owns the system's
        // app-icon + progress-ring presentation. A second activity displaces it.
        if activeBackgroundTask != nil, didFinish {
            await CompletionActivityManager.shared.showCompletion(
                completedCount: completedCount,
                failedCount: failedCount
            )
        }
        activeBackgroundTask?.setTaskCompleted(success: success)
        finishBackgroundRequest()
        self.backgroundTask = nil
    }

    nonisolated private static func backgroundProgressUnits(_ total: Int) -> Int {
        max(1, total * 1000)
    }

    nonisolated private static func elapsedMilliseconds(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1_000))
    }
}
