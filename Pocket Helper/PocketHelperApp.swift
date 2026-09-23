import SwiftData
import SwiftUI

@main
@MainActor
struct PocketHelperApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var messageCenter: MessageCenter
    @StateObject private var coordinator: ProcessingCoordinator
    @StateObject private var databaseController: ModelContainerController
    #if DEBUG
    @StateObject private var localization = LocalizationManager.shared
    #endif

    init() {
        PocketLog.info("Pocket Helper 启动，准备初始化服务")
        let settings = AppSettings()
        let messages = MessageCenter()
        let databaseController = ModelContainerController()
        let coordinator = ProcessingCoordinator(
            settings: settings,
            messageCenter: messages,
            photoLibrary: PhotoLibraryService(),
            transcoder: MediaTranscoder()
        )
        _settings = StateObject(wrappedValue: settings)
        _messageCenter = StateObject(wrappedValue: messages)
        _databaseController = StateObject(wrappedValue: databaseController)
        _coordinator = StateObject(wrappedValue: coordinator)
        // A background launch never evaluates the scene body, so wire the
        // database here; the view only has to cover later recovery retries.
        if let container = databaseController.container {
            coordinator.configure(context: container.mainContext)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let modelContainer = databaseController.container {
                    AppEntryView()
                        .environmentObject(settings)
                        .environmentObject(messageCenter)
                        .environmentObject(coordinator)
                        .modelContainer(modelContainer)
                } else {
                    DatabaseRecoveryView(
                        message: databaseController.errorMessage ?? String(localized: "Local data can't be opened right now. Please try again."),
                        retry: databaseController.retry
                    )
                }
            }
            #if DEBUG
            // Re-root the tree on language change so every String(localized:) re-resolves
            // against the overridden Bundle.main — no relaunch needed.
            .environmentObject(localization)
            .environment(\.locale, localization.locale)
            .id(localization.language.rawValue)
            #endif
        }
    }
}
