import SwiftUI

/// Accessibility belongs to the running app. Slack and Discord use the same registration.
struct NoticeAccess: View {
    @ObservedObject var studio: Studio
    @ObservedObject var monitor: LocalMessages
    @State private var confirming = false
    @State private var repairing = false
    @State private var result: NoticeRegistration.ResetResult?
    @State private var revision = 0
    @State private var checkedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Heading("Mac の通知  ·  Slack / Discord")
            Note("通知を表示する設定は各アプリで行います。Kiri がバナーと Dock のバッジを読み取るには、macOS の「アクセシビリティ」が必要です。")
            if monitor.authorization == .allowed {
                Label("Kiri \(NoticeRegistration.version) はアクセシビリティを利用できます", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Color.sea).fixedSize(horizontal: false, vertical: true)
            } else if monitor.authorization == .checking {
                Note(monitor.authorization.guidance)
            } else {
                Label("Kiri \(NoticeRegistration.version) はアクセシビリティを利用できません", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                switch result {
                case .cleared:
                    Note("古い登録を解除しました。「アクセシビリティ」で今の Kiri をオンにしてください。一覧にない場合は「＋」から以下のアプリを追加してください。")
                case .failed:
                    Note("自動で登録を解除できませんでした。「アクセシビリティ」で Kiri を選び「−」で外してから、「＋」で以下のアプリを追加し直してください。")
                default:
                    Note(monitor.authorization.guidance)
                }
                Text(Bundle.main.bundleURL.path).font(.caption.monospaced()).textSelection(.enabled)
                    .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                Button("この Kiri を Finder で表示") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }.buttonStyle(.link)
                Button("アクセシビリティ設定を開く") { NoticeRegistration.openSettings(request: true) }
                    .buttonStyle(SoftButton())
                if Bundle.main.bundleIdentifier == NoticeRegistration.identifier && result != .cleared {
                    Button(repairing ? "登録を解除しています…" : "Kiri の登録をやり直す…") {
                        confirming = true
                    }.buttonStyle(.link)
                }
            }
            HStack {
                Button("許可を再確認") { revision += 1 }
                if let checkedAt {
                    Text(checkedAt.formatted(date: .omitted, time: .standard) + " 確認")
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.quiet)
                }
            }
        }
        .disabled(repairing)
        .alert("Kiri のアクセシビリティ登録を解除しますか？", isPresented: $confirming) {
            Button("キャンセル", role: .cancel) {}
            Button("解除して設定を開く", role: .destructive) { repair() }
        } message: {
            Text("設定がオンでも利用できない場合に、Kiri の古い登録だけを解除します。ほかのアプリや権限は変更しません。続けてシステム設定で Kiri を許可し直してください。")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            revision += 1
        }
        .task(id: revision) {
            // Allow the system time to apply a change. Stop on success or when the pane disappears.
            for delay in [0, 600, 1400] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, !repairing else { return }
                studio.hub.recheckNotifications()
                checkedAt = Date()
                if monitor.authorization == .allowed {
                    result = nil
                    return
                }
            }
        }
    }

    private func repair() {
        guard !repairing else { return }
        repairing = true
        Task { @MainActor in
            let outcome = await NoticeRegistration.resetAfterConfirmation()
            repairing = false
            result = outcome
            revision += 1
            if outcome == .cleared { NoticeRegistration.openSettings(request: true) }
        }
    }
}

struct NoticeWidgetSetup: View {
    @ObservedObject var studio: Studio
    @ObservedObject var monitor: LocalMessages
    let kind: Kind

    var body: some View {
        Note("Bot は不要です。Mac に届く新しい通知と Dock のバッジを表示します。過去の投稿は取得しません。")
        if monitor.authorization == .allowed && monitor.targets.contains(kind) {
            Note(
                monitor.state == .limited
                    ? "通知センターへの接続を再試行しています。Dock のバッジは定期的に確認します。"
                    : "通知を待っています。\(kind.title) のバナーと通知プレビューをオンにしてください。")
        } else if monitor.authorization != .allowed {
            Note("上の「Mac の通知」で Kiri のアクセシビリティを確認してください。")
        }
        if !studio.current.slots.contains(where: { $0.kind == kind }) {
            Button("\(kind.title) をプレビューに追加") { studio.add(kind) }.buttonStyle(.link)
        } else if studio.library.draft.hidePrivate && !studio.display.builtin {
            Note("外部画面の非表示設定が有効です。内蔵画面のプレビューで確認できます。")
        }
    }
}
