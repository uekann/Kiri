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
    private var updater: SPUUpdater?
    private var driver: SPUStandardUserDriver?
    private var fallbackTimer: Timer?
    private var checking = false
    private let scheduledKey = "KiriLastVersionLookup"

    func start() {
        guard updater == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        fallbackTimer?.invalidate()
        automatic = UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true
        if let host = UpdateLocation.destination() {
            let driver = SPUStandardUserDriver(hostBundle: host, delegate: self)
            let engine = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: driver, delegate: nil)
            do {
                try engine.start()
                self.driver = driver
                updater = engine
                automatic = engine.automaticallyChecksForUpdates
                return
            } catch { /* A version lookup is still available when installation is unavailable. */  }
        }
        scheduleFallback()
    }

    var title: String { available.map { "Kiri " + $0 + " に更新…" } ?? "Kiri のアップデートを確認…" }
    func setAutomatic(_ enabled: Bool) {
        if let updater {
            updater.automaticallyChecksForUpdates = enabled
            automatic = updater.automaticallyChecksForUpdates
        } else {
            automatic = enabled
            UserDefaults.standard.set(enabled, forKey: "SUEnableAutomaticChecks")
            scheduleFallback()
        }
    }
    func check() {
        NSApp.activate(ignoringOtherApps: true)
        if updater == nil { start() }
        if let updater { updater.checkForUpdates() } else { lookup(manual: true) }
    }

    private func scheduleFallback() {
        fallbackTimer?.invalidate()
        guard automatic, updater == nil else { return }
        let last = UserDefaults.standard.object(forKey: scheduledKey) as? Date ?? .distantPast
        let delay = max(2, min(86400, last.addingTimeInterval(86400).timeIntervalSinceNow))
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.lookup(manual: false) }
        }
        timer.tolerance = min(1800, delay * 0.1)
        fallbackTimer = timer
    }

    private func lookup(manual: Bool) {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            defer {
                checking = false
                UserDefaults.standard.set(Date(), forKey: scheduledKey)
                scheduleFallback()
            }
            let alert = NSAlert()
            do {
                let latest = try await ReleaseLookup.latest()
                available = latest.compare(version, options: .numeric) == .orderedDescending ? latest : nil
                guard manual else { return }
                if available == nil {
                    alert.messageText = "Kiri " + version + " は最新です。"
                    alert.runModal()
                    return
                }
                alert.messageText = "Kiri " + latest + " が利用できます。"
                alert.informativeText = "起動中のアプリと一致する更新先を特定できません。配布ページから新しい版を入手できます。"
            } catch {
                guard manual else { return }
                alert.messageText = "GitHub で更新情報を確認できませんでした。"
                alert.informativeText = "ネットワークの状態をご確認のうえ、再度お試しください。"
            }
            alert.addButton(withTitle: "配布ページを開く")
            alert.addButton(withTitle: "閉じる")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(ReleaseLookup.downloads) }
        }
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
