import Photos
import PhotosUI
import SwiftData
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    @EnvironmentObject private var messageCenter: MessageCenter
    @Query(MediaJob.processingQueue) private var activeJobs: [MediaJob]
    @Query(MediaJob.readyToDeleteJobs) private var readyToDelete: [MediaJob]
    @Query(sort: \AppMessage.createdAt, order: .reverse) private var messages: [AppMessage]
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsLimitedLibraryPicker = false

    var body: some View {
        NavigationStack {
            Group {
                if coordinator.effectiveAuthorizationStatus == .notDetermined || coordinator.authorizationStatus == .denied || coordinator.authorizationStatus == .restricted {
                    onboarding
                } else {
                    dashboard
                }
            }
            .navigationTitle(AppIdentity.displayName)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        messageCenter.isPresentingMessages = true
                    } label: {
                        Image(systemName: messages.contains(where: { !$0.isRead }) ? "bell.badge.fill" : "bell")
                    }
                    .accessibilityLabel("Notifications")
                }
            }
        }
        .background(LimitedLibraryPicker(isPresented: $showsLimitedLibraryPicker))
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            Task { await coordinator.importPickedItems(items) }
        }
    }

    private var onboarding: some View {
        ContentUnavailableView {
            Label("Permission Required", systemImage: "camera.filters")
        } description: {
            if coordinator.effectiveAuthorizationStatus == .notDetermined {
                Text("Photo access lets you read allowed photos and videos and save converted copies to your library. You can review media before converting. Deleting originals requires a separate confirmation.")
            } else {
                Text("Photo library access is required to provide transcoding. Turn on photo access in Settings to continue.")
            }
        } actions: {
            if coordinator.effectiveAuthorizationStatus == .notDetermined {
                Button("Next") {
                    Task {
                        #if DEBUG
                        coordinator.debugSimulateNotDetermined = false
                        #endif
                        await coordinator.requestAccessAndScan()
                    }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    private var dashboard: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                statusCard
                actionRow

                if coordinator.authorizationStatus == .limited {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Automatic scanning is off with limited access. To import other media, add it to Allowed Photos, then select it again.", systemImage: "hand.raised.fill")
                        Button("Manage Allowed Photos") { showsLimitedLibraryPicker = true }
                            .buttonStyle(.bordered)
                    }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 14))
                }

                if activeJobs.isEmpty {
                    ContentUnavailableView(
                        "No Media Waiting",
                        systemImage: "checkmark.circle",
                        description: Text(coordinator.settings.autoDetectionScope.isAutomaticEnabled
                            ? String(localized: "When you open the app, it checks DJI Album for today's unprocessed \(coordinator.settings.autoDetectionScope.title).")
                            : String(localized: "Automatic detection is off. Tap Scan to check DJI Album for new media."))
                    )
                    .frame(minHeight: 250)
                } else {
                    let canClear = coordinator.canClearPendingQueue(activeJobs)
                    LazyVStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Queue")
                                .font(.title3.bold())
                            Spacer()
                            Button(canClear ? "Clear Queue" : "Reset") {
                                coordinator.resetPendingJobs()
                            }
                                .font(.subheadline)
                                .disabled(coordinator.isProcessing || coordinator.isScanning || coordinator.isImportingSelection)
                                .accessibilityHint(canClear
                                    ? "Removes pending tasks without deleting media from your albums"
                                    : "Returns items to pending; tap again to clear the queue")
                        }
                        ForEach(activeJobs) { job in
                            JobRow(job: job)
                        }
                    }
                }
            }
            .padding()
        }
        .refreshable { await coordinator.scanForNewAssets(force: true) }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(coordinator.isProcessing ? "Compressing" : "Ready")
                        .font(.title2.bold())
                    Group {
                        if let filename = coordinator.currentFilename {
                            Text(filename)
                        } else {
                            CompressionReductionText()
                        }
                    }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: coordinator.isProcessing ? "arrow.trianglehead.2.clockwise.rotate.90" : "sparkles")
                    .font(.title2)
                    .symbolEffect(.rotate, options: .repeat(.continuous), isActive: coordinator.isProcessing)
                    .foregroundStyle(.tint)
            }

            if coordinator.isProcessing {
                ProgressView(value: coordinator.overallProgress)
                    .tint(.accentColor)
                Text(coordinator.overallProgress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if coordinator.isProcessing {
                Button {
                    coordinator.pauseProcessing()
                } label: {
                    Label("Pause Queue", systemImage: "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else if !activeJobs.isEmpty {
                Button {
                    coordinator.startQueuedJobs()
                } label: {
                    Label(coordinator.isQueuePaused ? "Resume Conversion" : "Start Conversion", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            if readyToDelete.count > 0 {
                Divider()
                Button(role: .destructive) {
                    coordinator.requestDeleteConfirmation()
                } label: {
                    HStack {
                        Label("Delete \(readyToDelete.count) Originals", systemImage: "trash")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .accessibilityHint("Opens the delete-originals confirmation")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 24))
    }

    private var actionRow: some View {
        let isImportingSelection = coordinator.isImportingSelection
        return HStack(spacing: 10) {
            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: 50,
                matching: .any(of: [.images, .videos]),
                preferredItemEncoding: .current,
                photoLibrary: PHPhotoLibrary.shared()
            ) {
                Label(isImportingSelection ? "Reading" : "Select Media", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isImportingSelection)

            Button {
                Task { await coordinator.scanForNewAssets(force: true) }
            } label: {
                Label("Scan", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isScanning || coordinator.authorizationStatus != .authorized)
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

private struct CompressionReductionText: View {
    @Query private var jobs: [MediaJob]

    var body: some View {
        let savedBytes = jobs.reduce(0) { $0 + $1.savedBytes }
        Text("Total compression reduction: \(AppFormatters.byteString(savedBytes))")
    }
}

private struct JobRow: View {
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    let job: MediaJob

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            AssetThumbnailView(localIdentifier: job.sourceLocalIdentifier, mediaKind: job.mediaKind)
                .frame(width: 64, height: 64)
                .fixedSize()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(job.originalFilename)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(job.state.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Menu {
                        if coordinator.isProcessing {
                            Button {
                                coordinator.pauseProcessing()
                            } label: {
                                Label("Pause Queue", systemImage: "pause")
                            }
                        }
                        if !job.state.isActive {
                            Button {
                                coordinator.resetJob(jobIdentifier: job.sourceLocalIdentifier)
                            } label: {
                                Label("Reset to Pending", systemImage: "arrow.counterclockwise")
                            }
                        }
                        Button(role: .destructive) {
                            coordinator.removeJob(jobIdentifier: job.sourceLocalIdentifier)
                        } label: {
                            Label("Remove from Queue", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: job.progress)
                    .tint(color)
                if let error = job.errorDetails, job.state == .failed {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
    }

    private var color: Color {
        switch job.state {
        case .failed: .red
        case .paused: .orange
        default: .accentColor
        }
    }
}

struct InitialScanPreviewView: View {
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    @EnvironmentObject private var settings: AppSettings
    @State private var frameRates: [String: Double] = [:]

    private var estimate: OutputSizeEstimate {
        OutputSizeEstimate(
            videoQuality: settings.videoQuality, photoQuality: settings.photoQuality,
            liveResolution: settings.liveResolution
        )
    }

    private var estimatedSize: String {
        guard let bytes = estimate.total(for: coordinator.pendingInitialDescriptors, frameRates: frameRates) else {
            return String(localized: "Insufficient media information")
        }
        return String(localized: "About \(AppFormatters.byteString(bytes))")
    }

    private var originalSize: String {
        let items = coordinator.pendingInitialDescriptors
        guard !items.isEmpty, items.allSatisfy({ $0.estimatedBytes > 0 }) else {
            return String(localized: "Available After Reading")
        }
        return AppFormatters.byteString(items.reduce(0) { $0 + $1.estimatedBytes })
    }

    private func sizeDescription(_ bytes: Int64) -> String {
        bytes > 0 ? AppFormatters.byteString(bytes) : String(localized: "Available After Reading")
    }

    var body: some View {
        NavigationStack {
            List {
                if !coordinator.pendingPreviouslyProcessedIdentifiers.isEmpty {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(coordinator.pendingPreviouslyProcessedIdentifiers.count) selected items are in your conversion history")
                                    .font(.body.weight(.semibold))
                                Text("You can convert them again. This updates their history records and keeps previously saved copies in Photos.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if coordinator.pendingNonDJICount > 0 {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Includes \(coordinator.pendingNonDJICount) non-DJI/Pocket items")
                                    .font(.body.weight(.semibold))
                                Text("\(AppIdentity.displayName) can convert these too, but first confirm you chose them intentionally.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section {
                    LabeledContent("Items", value: "\(coordinator.pendingInitialDescriptors.count)")
                    LabeledContent("Original Size", value: originalSize)
                    LabeledContent("Estimated Output", value: estimatedSize)
                } footer: {
                    Text("Output size depends on the media and quality settings. Every output is validated before saving.")
                }

                Section("Media to Convert") {
                    ForEach(coordinator.pendingInitialDescriptors) { item in
                        HStack(alignment: .center, spacing: 16) {
                            AssetThumbnailView(localIdentifier: item.id, mediaKind: item.kind, cornerRadius: 10)
                                .frame(width: 64, height: 64)
                                .fixedSize()
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.originalFilename)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                Text("\(item.pixelWidth) × \(item.pixelHeight) · \(sizeDescription(item.estimatedBytes))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if coordinator.pendingInitialDescriptors.count > 1,
                                   let bytes = estimate.bytes(for: item, frameRate: frameRates[item.id]) {
                                    Text("Estimated output: \(AppFormatters.byteString(bytes))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if coordinator.pendingPreviouslyProcessedIdentifiers.contains(item.id) {
                                    Text("In Conversion History")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.orange)
                                }
                                if item.source == .other {
                                    Text("Non-DJI/Pocket media")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.orange)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(1)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle(coordinator.pendingScanTitle)
            .task(id: coordinator.pendingInitialDescriptors.map(\.id)) {
                let ids = coordinator.pendingInitialDescriptors.filter { $0.kind == .video }.map(\.id)
                let rates = await PhotoLibraryService.localFrameRates(for: ids)
                if !Task.isCancelled { frameRates = rates }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { coordinator.completeInitialScanWithoutProcessing() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(coordinator.pendingNonDJICount > 0 || !coordinator.pendingPreviouslyProcessedIdentifiers.isEmpty ? "Convert Anyway" : "Start Conversion") {
                        coordinator.confirmInitialBatch()
                    }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

/// An attached controller presents Apple's limited-library editor without requesting full access.
private struct LimitedLibraryPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard isPresented, !context.coordinator.isPresenting, controller.view.window != nil else { return }
        context.coordinator.isPresenting = true
        let coordinator = context.coordinator
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller) { _ in
            DispatchQueue.main.async {
                isPresented = false
                coordinator.isPresenting = false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var isPresenting = false
    }
}
