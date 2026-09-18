import SwiftData
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    @Query(sort: \MediaJob.updatedAt, order: .reverse) private var jobs: [MediaJob]
    @State private var showsClearHistoryConfirmation = false

    private var historyJobs: [MediaJob] {
        jobs.filter { $0.state.isHistoryRecord }
    }

    var body: some View {
        NavigationStack {
            List {
                if historyJobs.isEmpty {
                    ContentUnavailableView("No History Yet", systemImage: "clock")
                } else {
                    ForEach(historyJobs) { job in
                        HStack(alignment: .center, spacing: 16) {
                            AssetThumbnailView(
                                localIdentifier: job.outputLocalIdentifier ?? job.sourceLocalIdentifier,
                                mediaKind: job.mediaKind,
                                cornerRadius: 10
                            )
                            .frame(width: 64, height: 64)
                            .fixedSize()

                            VStack(alignment: .leading, spacing: 6) {
                                Text(job.outputFilename ?? job.originalFilename)
                                    .font(.body.weight(.medium))
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                HStack(spacing: 8) {
                                    Label(job.state.title, systemImage: job.mediaKind.symbol)
                                    if job.savedBytes > 0 {
                                        Text("Size reduced by \(AppFormatters.byteString(job.savedBytes))")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(1)

                            if job.state == .completed || job.state == .readyToDelete {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .fixedSize()
                            }
                        }
                        .padding(.vertical, 7)
                        .contentShape(.rect)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if [.failed, .paused, .skipped].contains(job.state) {
                                Button("Reset") {
                                    coordinator.resetJob(jobIdentifier: job.sourceLocalIdentifier)
                                }
                                .tint(.orange)
                                Button("Remove", role: .destructive) {
                                    coordinator.removeJob(jobIdentifier: job.sourceLocalIdentifier)
                                }
                            }
                        }
                    }
                }
            }
            .contentMargins(.top, 12, for: .scrollContent)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 72)
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showsClearHistoryConfirmation = true
                    } label: {
                        Label("Clear", systemImage: "trash")
                    }
                    .disabled(historyJobs.isEmpty)
                }
            }
            .alert("Clear history?", isPresented: $showsClearHistoryConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Clear", role: .destructive) {
                    coordinator.clearHistory()
                }
            } message: {
                Text("This clears in-app history only; it doesn't delete photos or videos from your system library.")
            }
        }
    }

    private func tint(for state: ProcessingState) -> Color {
        switch state {
        case .failed: .red
        case .skipped, .paused: .orange
        case .completed, .readyToDelete: .green
        default: .accentColor
        }
    }
}
