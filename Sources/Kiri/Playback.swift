import AppKit

/// Observe system playback events only while the Now Playing tile is on screen.
/// The optional helper is an unmodified Homebrew package. No artwork or timeline polling.
final class Playback {
    static var executable: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("MediaControl/bin/media-control"),
            FileManager.default.isExecutableFile(atPath: url.path)
        else { return nil }
        return url
    }
    private var process: Process?
    private var read: FileHandle?
    private var buffer = Data()
    private var stopWork: DispatchWorkItem?
    var onTrack: ((Track?) -> Void)?

    static func parse(_ data: Data) -> Track? {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let payload = message["payload"] as? [String: Any],
            let title = payload["title"] as? String, !title.isEmpty
        else { return nil }
        let bundle = payload["bundleIdentifier"] as? String ?? ""
        let source: Kind = bundle == "com.spotify.client" ? .spotify : bundle == "com.apple.Music" ? .music : .playing
        let name = (payload["processIdentifier"] as? Int32).flatMap {
            NSRunningApplication(processIdentifier: $0)?.localizedName
        }
        let artist = (payload["artist"] as? String)?.singleLine ?? ""
        return Track(
            source: source, title: title.singleLine, artist: artist.isEmpty ? name ?? source.title : artist,
            playing: payload["playing"] as? Bool ?? false, player: name)
    }
    func setEnabled(_ enabled: Bool) {
        stopWork?.cancel()
        if !enabled {
            guard process != nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.stop() }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
            return
        }
        guard let url = Self.executable, process == nil else { return }
        let p = Process()
        let out = Pipe()
        p.executableURL = url
        p.arguments = ["stream", "--no-diff", "--no-artwork", "--debounce=400"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        read = out.fileHandleForReading
        read?.readabilityHandler = { [weak self, weak p] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                guard let self, let p, self.process === p else { return }
                if data.isEmpty {
                    self.stop()
                    self.onTrack?(nil)
                    return
                }
                self.buffer.append(data)
                while let end = self.buffer.firstIndex(of: 10) {
                    let track = Self.parse(self.buffer.prefix(upTo: end))
                    self.buffer.removeSubrange(...end)
                    self.onTrack?(track)
                }
                if self.buffer.count > 256 * 1024 { self.buffer.removeAll() }
            }
        }
        process = p
        do { try p.run() } catch { stop() }
    }
    func stop() {
        read?.readabilityHandler = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
        read = nil
        buffer.removeAll()
    }
    deinit { stop() }
    static func control(_ command: Automation.Command) {
        guard let executable else { return }
        let p = Process()
        p.executableURL = executable
        switch command {
        case .previous: p.arguments = ["previous-track"]
        case .toggle: p.arguments = ["toggle-play-pause"]
        case .next: p.arguments = ["next-track"]
        }
        try? p.run()
    }
}
