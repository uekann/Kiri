import Foundation
import SQLite3

struct Allowance: Equatable, Codable {
    var name: String
    var fraction: Double?
    var count: Int?
    var reset: Date?
    var observed: Date
    func remaining(at now: Date) -> String {
        if let reset, reset <= now { return "—" }
        if let fraction { return Gauge(fraction).percent }
        if let count { return String(count) }
        return "—"
    }
}

struct ClaudeReader {
    var home = FileManager.default.homeDirectoryForCurrentUser
    private var projects: URL { home.appendingPathComponent(".claude/projects") }
    private let fm = FileManager.default
    private func files(_ folder: URL) -> [URL] {
        (try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]))
            ?? []
    }
    private func modified(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    static func time(_ number: Double) -> Date {
        Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
    }
    func sessions() -> [Entry] {
        var entries = [String: Entry]()
        var archived = Set<String>()
        let desktop = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        var candidates = [(URL, Date)]()
        for dir in files(desktop) {
            for sub in files(dir) {
                for url in files(sub) where url.pathExtension == "json" {
                    candidates.append((url, modified(url)))
                }
            }
        }
        struct Meta: Decodable {
            let sessionId: String
            let cliSessionId: String?
            let title: String?
            let cwd: String?
            let isArchived: Bool?
            let lastActivityAt: Double?
        }
        for (file, stamp) in candidates.sorted(by: { $0.1 > $1.1 }).prefix(24) {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                let meta = try? JSONDecoder().decode(Meta.self, from: data)
            else { continue }
            let id = meta.cliSessionId ?? meta.sessionId
            if meta.isArchived == true {
                archived.insert(id)
                continue
            }
            let label =
                meta.title?.singleLine ?? meta.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
            entries[id] = Entry(title: label, date: meta.lastActivityAt.map(Self.time) ?? stamp)
        }
        var logs = [(URL, Date)]()
        for dir in files(projects) {
            for file in files(dir) where file.pathExtension == "jsonl" {
                logs.append((file, modified(file)))
            }
        }
        let titleMark = Data("\"ai-title\"".utf8)
        let customMark = Data("\"custom-title\"".utf8)
        for (file, stamp) in logs.sorted(by: { $0.1 > $1.1 }).prefix(12) {
            let id = file.deletingPathExtension().lastPathComponent
            guard !archived.contains(id), let bytes = CodexReader.tail(file, bytes: 160 * 1024) else { continue }
            var title: String?
            for line in bytes.split(separator: 10).reversed() {
                let prefix = line.prefix(96)
                guard prefix.range(of: titleMark) != nil || prefix.range(of: customMark) != nil,
                    let item = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                else { continue }
                if let custom = item["customTitle"] as? String {
                    title = custom
                    break
                }
                if title == nil { title = item["aiTitle"] as? String }
            }
            let project =
                file.deletingLastPathComponent().lastPathComponent.split(separator: "-").last.map(String.init)
                ?? "Claude Code"
            let label = entries[id]?.title ?? title?.singleLine ?? project
            entries[id] = Entry(title: label, date: max(stamp, entries[id]?.date ?? .distantPast))
        }
        return Array(entries.values.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(6))
    }
    func limits(now: Date = Date(), file: URL = ClaudeStatus.snapshot) -> [Allowance] {
        var report = [Allowance]()
        if let bytes = try? Data(contentsOf: file),
            let saved = try? JSONDecoder().decode([Allowance].self, from: bytes),
            saved.contains(where: { ($0.reset ?? .distantPast) > now })
        {
            report = saved
        }
        let history = home.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
        guard let data = try? Data(contentsOf: history),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let last = (obj["samples"] as? [[String: Any]])?.last, let t = last["t"] as? Double,
            let usage = last["u"] as? [String: Any]
        else { return report }
        let stamp = Self.time(t)
        guard (0...3600).contains(now.timeIntervalSince(stamp)), stamp > (report.first?.observed ?? .distantPast)
        else { return report }
        let fresh: [Allowance] = [("fh", "5時間"), ("sd", "週間")].compactMap { key, label in
            guard let used = usage[key] as? Double, (0...100).contains(used) else { return nil }
            return Allowance(name: label, fraction: 1 - used / 100, observed: stamp)
        }
        return fresh.isEmpty ? report : fresh
    }
}

/// Optional, reversible statusLine integration. Only rates and reset timestamps are kept.
struct ClaudeStatus {
    static var snapshot: URL { Storage.root.appendingPathComponent("ClaudeUsage.json") }
    var settings = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    var restore = Storage.root.appendingPathComponent("ClaudeStatus.restore")
    var program = Bundle.main.executableURL
    static func parse(_ data: Data, now: Date) -> [Allowance] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let limits = obj["rate_limits"] as? [String: Any]
        else { return [] }
        return [("five_hour", "5時間"), ("seven_day", "週間")].compactMap { key, label in
            guard let item = limits[key] as? [String: Any], let used = item["used_percentage"] as? Double,
                (0...100).contains(used),
                let epoch = item["resets_at"] as? Double, epoch > 0
            else { return nil }
            return Allowance(name: label, fraction: 1 - used / 100, reset: ClaudeReader.time(epoch), observed: now)
        }
    }
    static func capture(forward: Bool) {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if forward { FileHandle.standardOutput.write(input) }
        let values = parse(input, now: Date())
        guard !values.isEmpty else { return }
        if let old = try? Data(contentsOf: snapshot),
            let previous = try? JSONDecoder().decode([Allowance].self, from: old),
            previous.map(\.fraction) == values.map(\.fraction), previous.map(\.reset) == values.map(\.reset),
            Date().timeIntervalSince(previous.first?.observed ?? .distantPast) < 300
        {
            return
        }
        try? JSONEncoder().encode(values).write(to: snapshot, options: .atomic)
    }
    var installed: Bool { FileManager.default.fileExists(atPath: restore.path) }
    func configure(enable: Bool) throws {
        let fm = FileManager.default
        let settings = self.settings.resolvingSymlinksInPath()
        let existed = fm.fileExists(atPath: settings.path)
        let original = existed ? try Data(contentsOf: settings) : Data("{}".utf8)
        guard var obj = try JSONSerialization.jsonObject(with: original) as? [String: Any] else {
            throw KiriError("Claude Code の設定を読み取れません。")
        }
        let status = obj["statusLine"] as? [String: Any]
        let oldCommand = status?["command"] as? String
        guard let program else { throw KiriError("Kiri の保存先を確認できません。") }
        if enable {
            guard !installed,
                obj["statusLine"] == nil || (status?["type"] as? String == "command" && oldCommand != nil),
                oldCommand?.contains("--kiri-claude") != true
            else { throw KiriError("既存のステータス設定を確認してください。") }
            let path = "'" + program.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let command =
                oldCommand.map { path + " --kiri-claude-forward | (\n" + $0 + "\n)" } ?? path + " --kiri-claude"
            var next = status ?? ["type": "command"]
            next["command"] = command
            var state: [String: Any] = ["expected": command]
            if let status { state["original"] = status }
            let backup = try JSONSerialization.data(withJSONObject: state)
            try fm.createDirectory(at: restore.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: restore.path, contents: backup, attributes: [.posixPermissions: 0o600]) else {
                throw KiriError("元の設定を保存できませんでした。")
            }
            obj["statusLine"] = next
        } else {
            let state = try JSONSerialization.jsonObject(with: Data(contentsOf: restore)) as? [String: Any]
            guard let expected = state?["expected"] as? String, expected == oldCommand else {
                throw KiriError("連携後にステータス表示が変更されたため、その設定を残しました。")
            }
            if let original = state?["original"] as? [String: Any], let command = original["command"] {
                var current = status ?? original
                current["command"] = command
                obj["statusLine"] = current
            } else {
                obj["statusLine"] = nil
            }
        }
        do {
            try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes = try JSONSerialization.data(
                withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            guard fm.fileExists(atPath: settings.path) == existed,
                !existed || (try? Data(contentsOf: settings)) == original
            else { throw KiriError("設定が変更されました。もう一度お試しください。") }
            try bytes.write(to: settings, options: .atomic)
        } catch {
            if enable { try? fm.removeItem(at: restore) }
            throw error
        }
        if !enable {
            try fm.removeItem(at: restore)
            if restore.deletingLastPathComponent() == Storage.root { try? fm.removeItem(at: Self.snapshot) }
        }
    }
}

struct GravityReader {
    var home = FileManager.default.homeDirectoryForCurrentUser
    func sessions() -> [Entry] {
        var entries = [String: Entry]()
        for dir in ["antigravity", "antigravity-cli"] {
            let file = home.appendingPathComponent(".gemini/\(dir)/conversation_summaries.db")
            for (id, item) in Self.recent(file)
            where (entries[id]?.date ?? .distantPast) < (item.date ?? .distantPast) {
                entries[id] = item
            }
        }
        return Array(entries.values.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(6))
    }
    private static func recent(_ file: URL) -> [(String, Entry)] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // A closed WAL database may have no sidecar files. Avoid creating any in read-only mode.
        let sealed = !FileManager.default.fileExists(atPath: file.path + "-wal")
        let uri = file.absoluteString + (sealed ? "?immutable=1" : "?mode=ro")
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            SELECT conversation_id,substr(title,1,180),strftime('%s',last_modified_time)
            FROM conversation_summaries WHERE nesting_depth=0 AND trim(title)!=''
            ORDER BY last_modified_time DESC LIMIT 8
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        var results = [(String, Entry)]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let key = sqlite3_column_text(stmt, 0), let value = sqlite3_column_text(stmt, 1) else { continue }
            let stamp = sqlite3_column_double(stmt, 2)
            results.append(
                (
                    String(cString: key),
                    Entry(title: String(cString: value).singleLine, date: Date(timeIntervalSince1970: stamp))
                ))
        }
        return results
    }
    var executable: URL? {
        [
            home.appendingPathComponent(".local/bin/agy"), URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy"),
        ]
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    static func arguments(version: String) throws -> [String] {
        guard let range = version.range(of: #"\b\d+\.\d+\.\d+\b"#, options: .regularExpression) else {
            throw KiriError("agy のバージョンを確認できません")
        }
        let release = String(version[range])
        if release.compare("1.5.22", options: .numeric) != .orderedAscending { return ["usage", "--json"] }
        guard release.compare("1.1.11", options: .numeric) != .orderedAscending else {
            throw KiriError("agy を更新してください")
        }
        return ["-p", "/usage", "--output-format", "json", "--print-timeout", "12s"]
    }
    func run(_ url: URL, _ args: [String]) throws -> Data {
        let process = Process()
        let out = Pipe()
        process.executableURL = url
        process.currentDirectoryURL = home
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: timeout)
        defer { timeout.cancel() }
        let result = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw KiriError("agy のログイン状態をご確認ください") }
        return result
    }
    func limits() throws -> [Allowance] {
        guard let url = executable else { throw KiriError("Antigravity CLI が見つかりません") }
        let version = String(decoding: try run(url, ["--version"]), as: UTF8.self)
        let args = try Self.arguments(version: version)
        let data = try run(url, args)
        let limits = Self.parse(data)
        guard !limits.isEmpty else { throw KiriError("アカウントの利用枠を取得できません") }
        return limits
    }
    static func parse(_ data: Data, now: Date = Date()) -> [Allowance] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let command = root["command"] as? [String: Any] ?? root
        let body = command["data"] as? [String: Any] ?? command
        guard let groups = body["groups"] as? [[String: Any]] else { return [] }
        var result = [Allowance]()
        let dateParser = ISO8601DateFormatter()
        for group in groups {
            let name = group["name"] as? String ?? ""
            let key = name.lowercased()
            let groupName =
                key == "gemini models"
                ? "Gemini" : key.contains("claude") && key.contains("gpt") ? "Claude/GPT" : name
            for bucket in group["buckets"] as? [[String: Any]] ?? [] {
                let window = bucket["window"] as? String ?? ""
                let period =
                    window == "weekly"
                    ? "週間" : window == "5h" ? "5h" : (window.isEmpty ? bucket["name"] as? String ?? "" : window)
                let fraction = bucket["remaining_fraction"] as? Double
                let count = bucket["remaining_amount"] as? Int
                guard fraction != nil || count != nil else { continue }
                let reset = bucket["reset_time"] as? String ?? ""
                result.append(
                    Allowance(
                        name: groupName + " " + period, fraction: fraction, count: count,
                        reset: dateParser.date(from: reset) ?? CodexReader.iso.date(from: reset), observed: now))
            }
        }
        return result
    }
}
