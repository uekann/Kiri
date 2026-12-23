import AppKit

struct Track: Equatable {
    var source: Kind
    var title: String
    var artist: String
    var playing: Bool
    var updated = Date()
    var player: String?
    static func notification(_ note: Notification, source: Kind) -> Self? {
        guard let info = note.userInfo, let title = info["Name"] as? String,
            let state = info["Player State"] as? String, state != "Stopped"
        else { return nil }
        return Track(
            source: source, title: title.singleLine, artist: info["Artist"] as? String ?? "",
            playing: state == "Playing")
    }
}
enum Automation {
    static let queue = DispatchQueue(label: "Kiri.automation", qos: .utility)
    static func bundle(_ kind: Kind) -> String {
        switch kind {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        default: return ""
        }
    }
    static func running(_ kind: Kind) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle(kind)).isEmpty
    }
    enum Command: String { case toggle = "playpause", next = "next track", previous = "previous track" }
    /// Only fixed commands and known bundle identifiers are passed to AppleScript.
    static func script(_ source: String) throws -> String {
        let script = Process()
        let out = Pipe()
        let err = Pipe()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        script.arguments = ["-e", "with timeout of 6 seconds\n" + source + "\nend timeout"]
        script.standardOutput = out
        script.standardError = err
        try script.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        script.waitUntilExit()
        if script.terminationStatus != 0 {
            let info = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw KiriError(info.contains("-1743") ? "オートメーションの許可が必要です" : "アプリから取得できませんでした")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    static func control(_ command: Command, for source: Kind) {
        if source == .playing {
            Playback.control(command)
            return
        }
        guard running(source), [.music, .spotify].contains(source) else { return }
        queue.async {
            _ = try? script("tell application id \"\(bundle(source))\" to \(command.rawValue)")
        }
    }
    static func nowPlaying(_ kind: Kind) throws -> Track? {
        guard running(kind) else { return nil }
        let text = try script(
            """
            tell application id "\(bundle(kind))"
              if player state is stopped then return ""
              set t to current track
              set flag to "0"
              if player state is playing then set flag to "1"
              return flag & tab & (name of t) & tab & (artist of t)
            end tell
            """)
        let fields = text.components(separatedBy: "\t")
        guard fields.count == 3 else { return nil }
        return Track(
            source: kind, title: fields[1].singleLine, artist: fields[2].singleLine, playing: fields[0] == "1")
    }
}
