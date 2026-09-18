import SwiftUI
import WhatsNewKit

/// Content and theme configuration only; WhatsNewKit owns the page and its actions.
struct AppReleaseNotesView: View {
    var isReplay = false
    let onFinish: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        WhatsNewView(
            whatsNew: releaseNotes,
            layout: WhatsNew.Layout(
                showsScrollViewIndicators: true,
                scrollViewBottomContentInset: dynamicTypeSize.isAccessibilitySize ? 260 : 180,
                contentSpacing: 36,
                contentPadding: .init(top: 40, leading: 8, bottom: 0, trailing: 8),
                featureListSpacing: 26,
                featureListPadding: .init(top: 0, leading: 0, bottom: 0, trailing: 0),
                featureImageWidth: 44,
                featureHorizontalSpacing: 16,
                featureHorizontalAlignment: .top,
                featureVerticalSpacing: 6,
                footerPrimaryActionButtonCornerRadius: 16
            )
        )
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("IntroductionBackground").ignoresSafeArea())
        .tint(Color("BrandBlue"))
    }

    private var releaseNotes: WhatsNew {
        WhatsNew(
            version: .init(stringLiteral: AppIntroduction.releaseVersion),
            title: .init(text: .init(String(localized: "\(AppIdentity.displayName) \(AppIntroduction.releaseVersion)\nWhat's New"))),
            features: [
                .init(
                    image: .init {
                        Image("IntroductionIcon")
                            .resizable()
                            .frame(width: 44, height: 44)
                            .clipShape(.rect(cornerRadius: 10))
                    },
                    title: .init(String(localized: "Photos, videos & Live Photos")),
                    subtitle: .init(String(localized: "Videos become HEVC, photos become HEIF. Live Photos supported, with separate controls for compression quality and motion resolution."))
                ),
                .init(
                    image: .init(systemName: "camera.on.rectangle.fill", foregroundColor: Color("BrandBlue")),
                    title: .init(String(localized: "Finds new media in your DJI album")),
                    subtitle: .init(String(localized: "With full photo access it detects new media in DJI Album; you can also pick photos and videos manually and confirm before converting."))
                ),
                .init(
                    image: .init(systemName: "list.bullet.rectangle.fill", foregroundColor: Color("BrandMediumBlue")),
                    title: .init(String(localized: "Progress and results at a glance")),
                    subtitle: .init(String(localized: "Watch progress, pause or resume the queue, and review results in History. New copies are saved to the \(PhotoLibraryService.albumName) album in Photos."))
                ),
                .init(
                    image: .init(systemName: "checkmark.shield.fill", foregroundColor: Color("BrandLightBlue")),
                    title: .init(String(localized: "On-device processing, originals your call")),
                    subtitle: .init(String(localized: "The app never uploads your media. Originals are deleted only after the new copy is saved, validated, and you confirm. iCloud originals may be downloaded by the system."))
                )
            ],
            primaryAction: .init(
                title: .init(isReplay ? String(localized: "Done") : String(localized: "Get Started")),
                backgroundColor: Color("BrandBlue"),
                onDismiss: onFinish
            ),
            secondaryAction: .init(
                title: .init(String(localized: "View the User Guide")),
                foregroundColor: Color("BrandBlue"),
                action: .present { UsageGuideSheet() }
            )
        )
    }
}

private struct UsageGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AppIntroductionView(destination: .welcome, isReplay: true) { dismiss() }
    }
}
