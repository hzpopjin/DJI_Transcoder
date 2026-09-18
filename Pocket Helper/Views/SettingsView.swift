import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: ProcessingCoordinator
    @State private var showsResetDetectionConfirmation = false
    @State private var introduction: IntroductionDestination?
    #if DEBUG
    @EnvironmentObject private var localization: LocalizationManager
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Video Quality", selection: $settings.videoQuality) {
                        ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Photo Quality", selection: $settings.photoQuality) {
                        ForEach(PhotoQuality.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Live Photo Motion", selection: $settings.liveResolution) {
                        ForEach(LiveMotionResolution.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Compression Quality")
                } footer: {
                    Text("Balanced baseline: 16 Mbps for 4K30, 6 Mbps for 1080p30, 2 Mbps for 720p30; +50% at 60 fps, +100% at 120 fps. Save Space is 80% of baseline, High Quality is 125%. 4K60/120 requires experimental confirmation before converting.")
                }

                Section("File Names") {
                    Picker("Naming Rule", selection: $settings.filenameRule) {
                        ForEach(FilenameRule.allCases) { Text($0.title).tag($0) }
                    }
                    switch settings.filenameRule {
                    case .originalWithSuffix:
                        TextField("Suffix", text: $settings.filenameSuffix)
                            .textInputAutocapitalization(.never)
                    case .automaticCounter:
                        LabeledContent("Next Number", value: String(format: "PH_%06d", settings.automaticCounter))
                    case .customTemplate:
                        TextField("Template", text: $settings.filenameTemplate)
                            .textInputAutocapitalization(.never)
                        Text("Available: {original}, {date}, {time}, {counter}, {media}")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    LabeledContent("Preview", value: filenamePreview)
                        .lineLimit(1)
                }

                Section {
                    Toggle("Prompt to delete originals after saving", isOn: $settings.deleteOriginals)
                } header: {
                    Text("Originals")
                } footer: {
                    Text("\(AppIdentity.displayName) never deletes silently. After conversion you confirm in the app first, then again through PhotoKit's system confirmation.")
                }

                Section {
                    Picker("Automatic Detection", selection: $settings.autoDetectionScope) {
                        ForEach(AutoDetectionScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    Toggle("Auto-convert after scanning", isOn: $settings.autoConvert)
                    Button {
                        showsResetDetectionConfirmation = true
                    } label: {
                        Label("Rescan Last 7 Days", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(coordinator.isScanning || coordinator.isProcessing)
                    .popover(
                        isPresented: $showsResetDetectionConfirmation,
                        attachmentAnchor: .rect(.bounds),
                        arrowEdge: .bottom
                    ) {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Rescan the last 7 days?")
                                .font(.headline)
                            Text("Only checks DJI Album for \(settings.autoDetectionScope.title) with no processing record; the Photos option includes regular photos and Live Photos.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("Cancel", role: .cancel) {
                                    showsResetDetectionConfirmation = false
                                }
                                Spacer()
                                Button("Start Scan") {
                                    showsResetDetectionConfirmation = false
                                    Task { await coordinator.resetDetectionAndScanRecentWeek() }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(20)
                        .frame(idealWidth: 320)
                        .presentationCompactAdaptation(.popover)
                    }
                } header: {
                    Text("Detection Scope")
                } footer: {
                    Text("Photos includes regular photos and Live Photos. The first scan starts at midnight today; afterwards only media added since the last scan is detected. With auto-convert on, newly found DJI media goes straight into the queue. Off disables automatic detection, so use Scan to check for new media. Rescan temporarily widens the window to the last 7 days.")
                }

                Section {
                    Label("Media is processed on this device only", systemImage: "lock.shield")
                    if #available(iOS 26.0, *) {
                        LabeledContent {
                            Text("Supported")
                                .foregroundStyle(.green)
                        } label: {
                            Label("Background Processing", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        }
                    } else {
                        LabeledContent {
                            Text("Not Supported")
                                .foregroundStyle(.secondary)
                        } label: {
                            Label("Background Processing", systemImage: "iphone")
                        }
                    }
                } header: {
                    Text("Privacy & Background")
                } footer: {
                    Text("Continued background conversion requires iOS 26 or later; on iOS 18–25 conversion still completes while the app is in the foreground.")
                }

                Section("About") {
                    LabeledContent("Version", value: "\(AppIntroduction.installedVersion) (\(AppIntroduction.installedBuild))")
                    Button {
                        introduction = .welcome
                    } label: {
                        Label("User Guide", systemImage: "book.closed")
                    }
                    Button {
                        introduction = .whatsNew
                    } label: {
                        Label("What’s New", systemImage: "sparkles")
                    }
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                }

                #if DEBUG
                Section {
                    Toggle("Simulate First-Launch Permission Screen", isOn: $coordinator.debugSimulateNotDetermined)
                    Picker("App Language", selection: debugLanguage) {
                        ForEach(LocalizationManager.Language.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button("Reset First-Run State", role: .destructive) {
                        resetFirstRunState()
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Debug builds only. Replays app-level first-run UI; the real photo permission can only be reset in system Settings or via simctl. Language changes apply immediately across the app.")
                }
                #endif
            }
            .navigationTitle("Settings")
            .sheet(item: $introduction) { destination in
                AppIntroductionView(destination: destination, isReplay: true) {
                    introduction = nil
                }
            }
        }
    }

    private var filenamePreview: String {
        let stem = FilenameGenerator.stem(
            originalFilename: "DJI_0001.MP4",
            kind: .video,
            rule: settings.filenameRule,
            suffix: settings.filenameSuffix,
            template: settings.filenameTemplate,
            counter: settings.automaticCounter,
            date: .now
        )
        return "\(stem).mov"
    }

    #if DEBUG
    private var debugLanguage: Binding<LocalizationManager.Language> {
        Binding(
            get: { localization.language },
            set: { localization.select($0) }
        )
    }

    private func resetFirstRunState() {
        UserDefaults.standard.removeObject(forKey: AppIntroduction.completedGuideKey)
        UserDefaults.standard.removeObject(forKey: AppIntroduction.seenReleaseKey)
        settings.completedInitialScan = false
        settings.automaticScanCheckpoint = AutomaticScanCheckpoint()
        settings.lastAutomaticDetectionDate = nil
    }
    #endif
}
