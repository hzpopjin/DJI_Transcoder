import Foundation
import Photos
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    @EnvironmentObject private var messageCenter: MessageCenter
    @Query(sort: \AppMessage.createdAt, order: .reverse) private var messages: [AppMessage]
    @Query(MediaJob.readyToDeleteJobs) private var readyToDelete: [MediaJob]
    @State private var hasEnteredBackground = false
    @State private var showsDeleteConfirmation = false

    var body: some View {
        ZStack(alignment: .top) {
            TabView {
                DashboardView()
                    .tabItem { Label("Convert", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") }
                HistoryView()
                    .tabItem { Label("History", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }

            if let banner = messageCenter.banner {
                BannerView(message: banner)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .task {
            await CompletionActivityManager.shared.dismissAll()
            coordinator.configure(context: modelContext)
            if coordinator.authorizationStatus == .authorized {
                await coordinator.scanForNewAssets()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await CompletionActivityManager.shared.dismissAll() }
                guard hasEnteredBackground else { break }
                hasEnteredBackground = false
                Task { await coordinator.scanForNewAssets() }
            case .inactive:
                coordinator.applicationWillResignActive()
            case .background:
                hasEnteredBackground = true
                coordinator.applicationDidEnterBackground()
            @unknown default:
                break
            }
        }
        .onChange(of: coordinator.deleteConfirmationRequestID) { _, requestID in
            guard requestID != nil else { return }
            Task { @MainActor in
                await Task.yield()
                showsDeleteConfirmation = true
            }
        }
        .sheet(isPresented: $messageCenter.isPresentingMessages) {
            MessageCenterView()
        }
        .sheet(isPresented: $coordinator.showsInitialPreview) {
            InitialScanPreviewView()
                .interactiveDismissDisabled()
        }
        .alert(
            "Delete \(readyToDelete.count) Originals?",
            isPresented: $showsDeleteConfirmation
        ) {
            Button("Delete Originals", role: .destructive) {
                Task { await coordinator.deleteReadyOriginals() }
            }
            Button("Keep Originals", role: .cancel) {
                coordinator.keepReadyOriginals()
            }
        } message: {
            Text("The compressed results are saved and validated. PhotoKit will show one more system confirmation.")
        }
        .alert(
            coordinator.experimentalVideoConfirmation.map {
                "4K\($0.frameRateMode) Experimental Conversion"
            } ?? "High-Frame-Rate Experimental Conversion",
            isPresented: Binding(
                get: { coordinator.experimentalVideoConfirmation != nil },
                set: { if !$0 { coordinator.declineExperimentalVideoConversion() } }
            )
        ) {
            Button("Continue Experimental Conversion") {
                coordinator.confirmExperimentalVideoConversion()
            }
            Button("Don't Convert", role: .cancel) {
                coordinator.declineExperimentalVideoConversion()
            }
        } message: {
            if let confirmation = coordinator.experimentalVideoConfirmation {
                Text("\(confirmation.filename) will keep about \(confirmation.frameRateMode) fps and convert at about \(String(format: "%.0f", confirmation.targetBitrate / 1_000_000)) Mbps. 4K high-frame-rate output depends on the device's HEVC encoding capability and may fail or take longer.")
            }
        }
        .overlay(alignment: .topTrailing) {
            if messages.contains(where: { !$0.isRead }) {
                Color.clear.frame(width: 1, height: 1).accessibilityLabel("Unread messages")
            }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [MediaJob.self, AppMessage.self], inMemory: true)
        .environmentObject(AppSettings())
        .environmentObject(MessageCenter())
        .environmentObject(ProcessingCoordinator(
            settings: AppSettings(),
            messageCenter: MessageCenter(),
            photoLibrary: PhotoLibraryService(),
            transcoder: MediaTranscoder()
        ))
}
