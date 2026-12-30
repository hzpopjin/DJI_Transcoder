import Foundation
import SwiftData

@Model
final class MediaJob {
    @Attribute(.unique) var sourceLocalIdentifier: String
    var outputLocalIdentifier: String?
    var originalFilename: String
    var outputFilename: String?
    var mediaKindRaw: String
    var stateRaw: String
    var progress: Double
    var originalBytes: Int64
    var outputBytes: Int64
    var createdAt: Date
    var updatedAt: Date
    var completedAt: Date?
    var errorDetails: String?
    var retryCount: Int

    init(descriptor: MediaAssetDescriptor, state: ProcessingState) {
        sourceLocalIdentifier = descriptor.id
        originalFilename = descriptor.originalFilename
        mediaKindRaw = descriptor.kind.rawValue
        stateRaw = state.rawValue
        progress = 0
        originalBytes = descriptor.estimatedBytes
        outputBytes = 0
        createdAt = .now
        updatedAt = .now
        retryCount = 0
    }

    var mediaKind: MediaKind {
        get { MediaKind(rawValue: mediaKindRaw) ?? .photo }
        set { mediaKindRaw = newValue.rawValue }
    }

    var state: ProcessingState {
        get { ProcessingState(rawValue: stateRaw) ?? .failed }
        set {
            stateRaw = newValue.rawValue
            updatedAt = .now
        }
    }

    /// Size reduction of successfully saved copies, not reclaimed device storage.
    var savedBytes: Int64 {
        guard state == .completed || state == .readyToDelete,
              outputLocalIdentifier != nil, outputBytes > 0 else { return 0 }
        return max(0, originalBytes - outputBytes)
    }
}

extension MediaJob {
    static var runnableQueue: FetchDescriptor<MediaJob> {
        let queued = ProcessingState.queued.rawValue
        let paused = ProcessingState.paused.rawValue
        return FetchDescriptor(
            predicate: #Predicate { $0.stateRaw == queued || $0.stateRaw == paused },
            sortBy: [SortDescriptor(\.createdAt)]
        )
    }

    static var processingQueue: FetchDescriptor<MediaJob> {
        // Unrecognized older states read as .failed and stay visible for retry.
        let excluded = ProcessingState.allCases.filter { !$0.isInProcessingQueue }.map(\.rawValue)
        return FetchDescriptor(
            predicate: #Predicate { !excluded.contains($0.stateRaw) },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
    }

    static var readyToDeleteJobs: FetchDescriptor<MediaJob> {
        let ready = ProcessingState.readyToDelete.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.stateRaw == ready })
    }
}

@Model
final class AppMessage {
    var id: UUID
    var severityRaw: String
    var jobIdentifier: String?
    var stage: String
    var title: String
    var details: String
    var errorCode: String?
    var isRead: Bool
    var createdAt: Date
    var actionRaw: String

    init(
        severity: MessageSeverity,
        jobIdentifier: String? = nil,
        stage: String,
        title: String,
        details: String,
        errorCode: String? = nil,
        action: MessageAction = .none
    ) {
        id = UUID()
        severityRaw = severity.rawValue
        self.jobIdentifier = jobIdentifier
        self.stage = stage
        self.title = title
        self.details = details
        self.errorCode = errorCode
        isRead = false
        createdAt = .now
        actionRaw = action.rawValue
    }

    var severity: MessageSeverity { MessageSeverity(rawValue: severityRaw) ?? .error }
    var action: MessageAction { MessageAction(rawValue: actionRaw) ?? .none }
}
