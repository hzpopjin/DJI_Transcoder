import SwiftUI

/// Keep startup scans and their sheets out of the introduction's presentation lifecycle.
struct AppEntryView: View {
    @AppStorage(AppIntroduction.completedGuideKey) private var hasCompletedGuide = false
    @AppStorage(AppIntroduction.seenReleaseKey) private var lastSeenRelease = ""

    var body: some View {
        if let destination = IntroductionDestination.automatic(
            hasCompletedGuide: hasCompletedGuide,
            lastSeenRelease: lastSeenRelease,
            currentRelease: AppIntroduction.releaseVersion
        ) {
            AppIntroductionView(destination: destination) {
                lastSeenRelease = AppIntroduction.releaseVersion
                hasCompletedGuide = true
            }
        } else {
            ContentView()
        }
    }
}

struct AppIntroductionView: View {
    let destination: IntroductionDestination
    var isReplay = false
    let onFinish: () -> Void

    var body: some View {
        switch destination {
        case .welcome:
            WelcomeGuideView(isReplay: isReplay, onFinish: onFinish)
        case .whatsNew:
            AppReleaseNotesView(isReplay: isReplay, onFinish: onFinish)
        }
    }
}

private struct WelcomeGuideView: View {
    var isReplay = false
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page = 0
    @AccessibilityFocusState private var headingFocused: Bool

    private var isLastPage: Bool { page == 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    guideHeader
                    guideContent
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .id(page)
            .background(Color("IntroductionBackground").ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle(AppIdentity.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isReplay ? "Close" : "Start Now", action: onFinish)
                        .accessibilityIdentifier("introduction.skip")
                }
            }
        }
        .tint(Color("BrandBlue"))
    }

    private var eyebrow: String {
        switch page {
        case 0: AppIdentity.displayName
        case 1: String(localized: "Three simple steps to start converting")
        default: String(localized: "Every original stays your call")
        }
    }

    private var headline: String {
        switch page {
        case 0: String(localized: "Lighter memories.\nMore room for the good stuff.")
        case 1: String(localized: "From picking media\nto saving new copies.")
        default: String(localized: "Process with confidence.\nKeep originals safely.")
        }
    }

    private var intro: String {
        switch page {
        case 0: String(localized: "Compress photos, videos, and Live Photos on iPhone and iPad to free up space for your next shoot.")
        case 1: String(localized: "Set quality first, then pick your media. Progress and results are all viewable in the app.")
        default: String(localized: "Results are saved separately. Only delete originals once you're happy with the copies.")
        }
    }

    private var guideHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            if page == 0 {
                Image("IntroductionIcon")
                    .resizable()
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 22))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: page == 1 ? "slider.horizontal.3" : "checkmark.shield.fill")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(Color("BrandBlue"))
                    .frame(width: 72, height: 72)
                    .background(.blue.opacity(0.09), in: .rect(cornerRadius: 24))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(eyebrow)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color("BrandBlue"))
                Text(headline)
                    .font(.largeTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headingFocused)
                    .accessibilityIdentifier("introduction.heading")
                Text(intro)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var guideContent: some View {
        switch page {
        case 0:
            card {
                feature(String(localized: "Videos to HEVC"), detail: String(localized: "Choose Save Space, Balanced, or High Quality as needed."), symbol: "video.fill", color: Color("BrandBlue"))
                Divider()
                feature(String(localized: "Photos to HEIF"), detail: String(localized: "Compress still photos, including the photo and motion parts of Live Photos."), symbol: "livephoto", color: Color("BrandMediumBlue"))
                Divider()
                feature(String(localized: "Easier DJI media organization"), detail: String(localized: "Detects new media in DJI Album, or pick photos and videos manually."), symbol: "photo.stack.fill", color: Color("BrandLightBlue"))
            }
        case 1:
            card {
                feature(String(localized: "01  Set quality first"), detail: String(localized: "Adjust video and photo quality and file names in Settings. Defaults are fine for first use."), symbol: "slider.horizontal.3", color: Color("BrandBlue"))
                Divider()
                feature(String(localized: "02  Select and start converting"), detail: String(localized: "In Convert, allow photo access, tap Select Media or Scan, confirm the list, then start. Nothing converts automatically by default."), symbol: "photo.badge.plus", color: Color("BrandMediumBlue"))
                Divider()
                feature(String(localized: "03  Review saved results"), detail: String(localized: "Find new copies in the \(PhotoLibraryService.albumName) album in Photos, and check results and space saved in History."), symbol: "checkmark.circle.fill", color: Color("BrandLightBlue"))
            }
            note(String(localized: "Automatic detection requires full photo access; with limited access you can still manually pick media you've allowed."), symbol: "photo.badge.checkmark")
        default:
            card {
                feature(String(localized: "Media converts on this device"), detail: String(localized: "The app never uploads your media. Originals in iCloud may be downloaded by the system."), symbol: "iphone", color: Color("BrandBlue"))
                Divider()
                feature(String(localized: "Save, validate, then confirm"), detail: String(localized: "The delete-originals option appears only after the new copy is saved and validated; deleting still needs your confirmation and the system's."), symbol: "checkmark.shield.fill", color: Color("BrandLightBlue"))
                Divider()
                feature(String(localized: "Let conversions finish"), detail: String(localized: "On iOS 26 and later the system can continue processing in the background; on earlier versions keep the app in the foreground."), symbol: "clock.arrow.circlepath", color: Color("BrandMediumBlue"))
            }
            note(String(localized: "4K 60/120 fps conversion is experimental; you'll be asked again before it starts and results depend on device capability. Try a few items first."), symbol: "info.circle")
            NavigationLink {
                PrivacyPolicyView()
            } label: {
                Label("Read the Privacy Policy", systemImage: "hand.raised")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 12) {
            Group {
                HStack(spacing: 8) {
                    ForEach(0..<3) { index in
                        Capsule()
                            .fill(index == page ? Color("BrandBlue") : Color.secondary.opacity(0.25))
                            .frame(width: index == page ? 24 : 8, height: 6)
                    }
                    Text("\(page + 1) / 3")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "User guide, page \(page + 1) of 3"))
            }

            footerLayout {
                if page > 0 {
                    Button("Back") { changePage(by: -1) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 48)
                }
                Button {
                    if !isLastPage { changePage(by: 1) }
                    else { onFinish() }
                } label: {
                    Text(!isLastPage ? "Continue" : (isReplay ? "Done" : "Get Started"))
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 16))
                .accessibilityIdentifier("introduction.continue")
            }
            Text("You can revisit this anytime in Settings")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(Color("IntroductionBackground"))
    }

    private var footerLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private func changePage(by amount: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            page += amount
        }
        headingFocused = true
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
    }

    private func feature(_ title: String, detail: String, symbol: String, color: Color) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 42, height: 42)
                .background(color.opacity(0.10), in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("欢迎") {
    AppIntroductionView(destination: .welcome, onFinish: {})
}

#Preview("What’s New") {
    AppIntroductionView(destination: .whatsNew, onFinish: {})
}
