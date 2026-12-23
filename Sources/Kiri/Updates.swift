import AppKit
import Sparkle
import SwiftUI

/// Sparkle owns the single daily check, signature validation, installation and relaunch.
@MainActor
final class KiriUpdates: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = KiriUpdates()
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    @Published private(set) var available: String? {
        didSet { indicatorChanged?(available != nil) }
    }
    @Published private(set) var automatic = false
    var indicatorChanged: ((Bool) -> Void)?
    private var controller: SPUStandardUpdaterController?

    func start() {
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let driver = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        controller = driver
        driver.startUpdater()
        automatic = driver.updater.automaticallyChecksForUpdates
    }

    var title: String { available.map { "Kiri " + $0 + " に更新…" } ?? "Kiri のアップデートを確認…" }
    func setAutomatic(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        automatic = updater.automaticallyChecksForUpdates
    }
    func check() {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // Keep scheduled reminders in the menu bar. A manual check opens Sparkle's installation dialog.
    var supportsGentleScheduledUpdateReminders: Bool { true }
    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }
    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        available = update.displayVersionString
    }
    func standardUserDriverWillFinishUpdateSession() { available = nil }
}

struct UpdateSettings: View {
    @ObservedObject var updates = KiriUpdates.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Kiri " + updates.version)
            Toggle("新しいバージョンを自動で確認", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
            Note("GitHub Releases を1日ごとに確認します。インストールすると Kiri が再起動します。")
            Button(updates.title) { updates.check() }.buttonStyle(SoftButton())
        }
    }
}
