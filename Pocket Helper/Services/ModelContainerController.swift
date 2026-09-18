import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class ModelContainerController: ObservableObject {
    typealias ContainerFactory = () throws -> ModelContainer

    @Published private(set) var container: ModelContainer?
    @Published private(set) var errorMessage: String?

    private let factory: ContainerFactory

    init(factory: @escaping ContainerFactory = {
        let applicationSupportDirectory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try FileManager.default.createDirectory(
            at: applicationSupportDirectory,
            withIntermediateDirectories: true
        )
        return try ModelContainer(for: MediaJob.self, AppMessage.self)
    }) {
        self.factory = factory
        retry()
    }

    func retry() {
        do {
            let container = try factory()
            self.container = container
            errorMessage = nil
            PocketLog.info("SwiftData 数据库初始化完成，目录已就绪")
        } catch {
            container = nil
            errorMessage = Self.userFacingErrorMessage
            PocketLog.error("SwiftData 数据库初始化失败")
        }
    }

    nonisolated static let userFacingErrorMessage = String(localized: "Local records can't be opened right now. Check your device storage and try again; existing records won't be deleted automatically.")
}

struct DatabaseRecoveryView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Can't Open Local Records", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Retry", action: retry)
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}
