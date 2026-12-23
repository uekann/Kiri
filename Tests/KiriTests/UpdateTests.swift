import Sparkle
import XCTest

@testable import Kiri

private final class AppcastProbe: NSObject, SPUUpdaterDelegate {
    var loaded = false
    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        loaded = !appcast.items.isEmpty
    }
}

final class UpdateTests: XCTestCase {
    func testVersionLookupOnlyAcceptsPublishedReleases() throws {
        func version(_ tag: String, draft: Bool = false, prerelease: Bool = false) throws -> String {
            let json = try JSONSerialization.data(withJSONObject: [
                "tag_name": tag, "draft": draft, "prerelease": prerelease,
            ])
            return try ReleaseLookup.version(from: json)
        }
        XCTAssertEqual(try version("v1.3"), "1.3")
        XCTAssertEqual(try version("v1.10.2"), "1.10.2")
        XCTAssertThrowsError(try version("v1.3", draft: true))
        XCTAssertThrowsError(try version("v1.3", prerelease: true))
        XCTAssertThrowsError(try version("v1.3-beta"))
        XCTAssertTrue(UpdateLocation.applicationDirectories.contains { $0.path == "/Applications" })
        XCTAssertTrue(
            UpdateLocation.applicationDirectories.contains {
                $0.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
            })
        XCTAssertEqual(UpdateLocation.destination(running: .main, directories: [], isReadOnly: { _ in false }), .main)
        XCTAssertNil(UpdateLocation.destination(running: .main, directories: [], isReadOnly: { _ in true }))
    }

    @MainActor func testReadOnlyHostFindsVerifiedInstallation() async throws {
        guard let path = ProcessInfo.processInfo.environment["KIRI_UPDATE_TEST"] else {
            throw XCTSkip("読み取り専用のディスクイメージを用意した場合のみ実行します。")
        }
        let root = URL(fileURLWithPath: path)
        let running = try XCTUnwrap(Bundle(url: root.appendingPathComponent("mounted/Kiri.app")))
        let folder = root.appendingPathComponent("Applications")
        XCTAssertTrue(UpdateLocation.readOnly(running.bundleURL))
        XCTAssertNil(UpdateLocation.destination(running: running, directories: []))
        XCTAssertNil(UpdateLocation.destination(running: running, directories: [folder, folder]))
        let installed = try XCTUnwrap(UpdateLocation.destination(running: running, directories: [folder]))
        XCTAssertEqual(installed.bundleURL.path, folder.appendingPathComponent("Kiri.app").path)
        XCTAssertFalse(UpdateLocation.readOnly(installed.bundleURL))
        let userDriver = SPUStandardUserDriver(hostBundle: installed, delegate: nil)
        let probe = AppcastProbe()
        let updater = SPUUpdater(
            hostBundle: installed, applicationBundle: installed, userDriver: userDriver, delegate: probe)
        try updater.start()
        updater.checkForUpdateInformation()
        for _ in 0..<120 where updater.sessionInProgress { try await Task.sleep(nanoseconds: 150_000_000) }
        XCTAssertFalse(updater.sessionInProgress)
        XCTAssertTrue(probe.loaded)
        XCTAssertNotNil(updater.lastUpdateCheckDate)
        let latest = try await ReleaseLookup.latest()
        XCTAssertFalse(latest.isEmpty)
    }
}
