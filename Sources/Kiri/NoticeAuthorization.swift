import AppKit
import ApplicationServices

/// The system reports access for this process, not the value of a switch in System Settings.
/// A previously trusted version is only a hint for recovery, never a grant.
enum NoticeAuthorization: Equatable {
    case checking, allowed, unavailable
    case changedVersion(String)

    init(trusted: Bool, current: String, lastTrusted: String?) {
        if trusted {
            self = .allowed
        } else if let lastTrusted, !lastTrusted.isEmpty, !current.isEmpty, current != lastTrusted {
            self = .changedVersion(lastTrusted)
        } else {
            self = .unavailable
        }
    }

    var guidance: String {
        switch self {
        case .checking: return "アクセシビリティを確認しています。"
        case .allowed: return "アクセシビリティを利用できます。"
        case .unavailable:
            return "「アクセシビリティ」で Kiri をオンにしてください。すでにオンでも、以前の版の登録が残っていると現在の Kiri に許可が反映されません。"
        case .changedVersion(let previous):
            return "Kiri \(previous) では利用できました。更新でアプリの署名が変わると、設定がオンのままでも再登録が必要になる場合があります。"
        }
    }
}

enum NoticeRegistration {
    static let identifier = "local.kiri.desktop"
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    static let historyKey = "KiriLastTrustedAccessibilityVersion"

    static func check() -> NoticeAuthorization {
        let trusted = AXIsProcessTrusted()
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: historyKey)
        if trusted, Bundle.main.bundleIdentifier == identifier, !version.isEmpty, previous != version {
            defaults.set(version, forKey: historyKey)
        }
        return NoticeAuthorization(trusted: trusted, current: version, lastTrusted: previous)
    }

    enum ResetResult: Equatable {
        case alreadyAllowed, cleared, failed
    }

    // Only called after the user confirms the repair. Never fall back to a wider reset.
    static func reset(
        bundleID: String?, trusted: () -> Bool, execute: ([String]) throws -> Int32
    ) -> ResetResult {
        guard bundleID == identifier else { return .failed }
        guard !trusted() else { return .alreadyAllowed }
        let result = try? execute(["reset", "Accessibility", identifier])
        return result == 0 ? .cleared : .failed
    }

    static func resetAfterConfirmation() async -> ResetResult {
        await Task.detached(priority: .userInitiated) {
            reset(bundleID: Bundle.main.bundleIdentifier, trusted: { AXIsProcessTrusted() }) { arguments in
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                task.arguments = arguments
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                try task.run()
                task.waitUntilExit()
                return task.terminationStatus
            }
        }.value
    }

    @MainActor static func openSettings(request: Bool) {
        if request, !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            // macOS handles the prompt asynchronously. The return value is not the user's answer.
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
