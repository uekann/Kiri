import SwiftUI

struct GmailForm: View {
    @ObservedObject var studio: Studio
    @State private var address = ""
    @State private var password = ""
    @State private var task: Task<Void, Never>?
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Gmail")
            if let id = studio.library.sources.gmailID {
                Label("Gmail に直接接続済み", systemImage: "checkmark.circle.fill").foregroundStyle(Color.sea)
                Note("受信トレイの最近の6件を既読にせず取得します。設定を解除するとキーチェーンから認証情報を削除します。")
                Button("接続を解除", role: .destructive) {
                    do {
                        try GmailAccount.remove(id: id)
                        studio.library.sources.gmailID = nil
                        message = ""
                    } catch { studio.error = error.localizedDescription }
                }.buttonStyle(SoftButton())
            } else {
                Note("Google の2段階認証を有効にし、Kiri 用のアプリ パスワードを発行してください。Google アカウントの通常のパスワードは入力しないでください。")
                Link("Google でアプリ パスワードを作成", destination: URL(string: "https://myaccount.google.com/apppasswords")!)
                Group {
                    TextField("Gmail アドレス", text: $address)
                    SecureField("16文字のアプリ パスワード", text: $password).onSubmit(connect)
                }.textFieldStyle(.roundedBorder).controlSize(.regular).disabled(task != nil)
                HStack {
                    Button("接続して保存", action: connect).buttonStyle(SoftButton())
                        .disabled(task != nil || address.isEmpty || password.isEmpty)
                    if task != nil {
                        ProgressView().controlSize(.small)
                        Button("中止") { task?.cancel() }.buttonStyle(.plain)
                    }
                }
                Note("Google の IMAP に直接接続し、件名・差出人・受信時刻を表示します。認証情報はこのMacのキーチェーンに保存します。")
            }
            if !message.isEmpty { Note(message) }
        }
        .onDisappear {
            task?.cancel()
            password = ""
        }
    }
    private func connect() {
        guard task == nil else { return }
        message = ""
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let account = try GmailAccount(address: address, password: password)
                password = ""
                _ = try await GmailInbox.recent(account)
                try Task.checkCancellation()
                let id = UUID()
                try account.save(id: id)
                address = ""
                studio.library.sources.gmailID = id
                message = "「配置」から Gmail を選んでください。"
            } catch {
                if !Task.isCancelled { message = (error as? KiriError)?.errorDescription ?? "Gmail に接続できませんでした。" }
            }
        }
    }
}
