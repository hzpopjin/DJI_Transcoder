import XCTest
@testable import Pocket_Helper

@MainActor
final class AppIntroductionTests: XCTestCase {
    func testReleaseNotesMatchInstalledVersion() {
        XCTAssertEqual(AppIntroduction.releaseVersion, Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
    }

    func testFirstLaunchShowsGuideBeforeReleaseNotes() {
        XCTAssertEqual(destination(completed: false, seen: ""), .welcome)
    }

    func testCompletedCurrentReleaseGoesStraightToApp() {
        XCTAssertNil(destination(completed: true, seen: AppIntroduction.releaseVersion))
    }

    func testNewReleaseShowsWhatsNewWithoutRepeatingGuide() {
        XCTAssertEqual(destination(completed: true, seen: "1.0"), .whatsNew)
    }

    func testUnfinishedGuideResumesEvenIfReleaseWasMarkedSeen() {
        XCTAssertEqual(destination(completed: false, seen: AppIntroduction.releaseVersion), .welcome)
    }

    func testExistingGuideCompletionWithMissingReleaseShowsWhatsNew() {
        XCTAssertEqual(destination(completed: true, seen: ""), .whatsNew)
    }

    private func destination(completed: Bool, seen: String) -> IntroductionDestination? {
        IntroductionDestination.automatic(
            hasCompletedGuide: completed,
            lastSeenRelease: seen,
            currentRelease: AppIntroduction.releaseVersion
        )
    }
}
