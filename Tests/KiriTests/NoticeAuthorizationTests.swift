import XCTest

@testable import Kiri

final class NoticeAuthorizationTests: XCTestCase {
    func testAuthorizationIsAlwaysBasedOnCurrentProcess() {
        for previous in [nil, "", "1.1", "1.4.2"] as [String?] {
            let available = NoticeAuthorization(trusted: true, current: "1.4.2", lastTrusted: previous)
            XCTAssertEqual(available, .allowed)
            let lost = NoticeAuthorization(trusted: false, current: "1.4.2", lastTrusted: previous)
            XCTAssertEqual(lost, previous == "1.1" ? .changedVersion("1.1") : .unavailable)
            XCTAssertFalse(lost.guidance.contains("未許可"))
        }
        XCTAssertEqual(NoticeAuthorization(trusted: false, current: "", lastTrusted: "1.1"), .unavailable)
    }

    func testReRegistrationIsScopedToAccessibilityForThisBundleOnly() {
        var commands = [[String]]()
        let result = NoticeRegistration.reset(bundleID: "local.kiri.desktop", trusted: { false }) { args in
            commands.append(args)
            return 0
        }
        XCTAssertEqual(result, .cleared)
        XCTAssertEqual(commands, [["reset", "Accessibility", "local.kiri.desktop"]])
    }

    func testRepairCannotResetAnAuthorizedAppOrADifferentBundle() {
        for id in [nil, "", "org.example.test", "local.kiri.desktop.helper"] as [String?] {
            let result = NoticeRegistration.reset(bundleID: id, trusted: { false }) { _ in
                XCTFail("Unexpected execution")
                return 0
            }
            XCTAssertEqual(result, .failed)
        }
        let allowed = NoticeRegistration.reset(bundleID: "local.kiri.desktop", trusted: { true }) { _ in
            XCTFail("The user authorized this build while the dialog was open")
            return 0
        }
        XCTAssertEqual(allowed, .alreadyAllowed)
    }

    func testFailureNeverFallsBackToResettingAllAppsOrOtherPermissions() {
        var count = 0
        for mode in [0, 1] {
            let result = NoticeRegistration.reset(bundleID: "local.kiri.desktop", trusted: { false }) { args in
                count += 1
                XCTAssertEqual(args, ["reset", "Accessibility", "local.kiri.desktop"])
                if mode == 0 { throw CocoaError(.fileReadNoPermission) }
                return 1
            }
            XCTAssertEqual(result, .failed)
        }
        XCTAssertEqual(count, 2)
    }

    @MainActor func testRecheckBeforeWidgetPlacementDoesNotStartMonitoring() {
        let hub = LiveData()
        XCTAssertEqual(hub.local.authorization, .checking)
        hub.recheckNotifications()
        XCTAssertNotEqual(hub.local.authorization, .checking)
        XCTAssertEqual(hub.local.state, .idle)
        XCTAssertTrue(hub.local.targets.isEmpty)
        XCTAssertFalse(hub.scheduled)
    }
}
