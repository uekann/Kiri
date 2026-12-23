import Foundation
import SQLite3

struct Entry: Equatable {
    var title: String
    var detail: String = ""
    var date: Date? = nil
    var endDate: Date? = nil
}
struct Quota: Equatable {
    var remaining: Gauge
    var window: Int
    var reset: Date
    var label: String {
        if window % 10080 == 0 { return window == 10080 ? "週間" : "\(window/10080)週間" }
        if window % 1440 == 0 { return "\(window/1440)日" }
        if window % 60 == 0 { return "\(window/60)時間" }
        return "\(window)分"
    }
}
struct CodexSnapshot: Equatable {
    var items = [Entry]()
    var quotas = [Quota]()
    var observed: Date?
}
/// Only the thread index and bounded tails of the most recently updated rollouts are needed.
struct CodexReader {
    var root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    private var lastFile: URL?
    private var modified: Date?
    private var cached = CodexSnapshot()

    private func threadIndex() -> [(Entry, URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let dbs = files.filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") }.sorted {
            $0.compare($1, options: .numeric) == .orderedDescending
        }
        guard let file = dbs.first else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(root.appendingPathComponent(file).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        for title in ["coalesce(nullif(name,''),substr(title,1,96))", "substr(title,1,96)"] {
            let query =
                "SELECT \(title), updated_at, rollout_path FROM threads WHERE archived=0 ORDER BY updated_at DESC LIMIT 8"
            if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK { break }
        }
        guard let statement else { return [] }
        var rows = [(Entry, URL)]()
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let name = sqlite3_column_text(statement, 0), let path = sqlite3_column_text(statement, 2) else {
                continue
            }
            let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
            let entry = Entry(title: String(cString: name).singleLine, date: date)
            rows.append((entry, URL(fileURLWithPath: String(cString: path))))
        }
        return rows
    }
    static func tail(_ url: URL, bytes: UInt64 = 512 * 1024) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        do {
            try handle.seek(toOffset: size > bytes ? size - bytes : 0)
            return try handle.read(upToCount: Int(bytes))
        } catch { return nil }
    }
    private func fallback() -> [Entry] {
        guard let index = Self.tail(root.appendingPathComponent("session_index.jsonl")) else { return [] }
        var entries = [Entry]()
        var seen = Set<String>()
        for row in index.split(separator: 10).reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: row) as? [String: Any],
                let id = obj["id"] as? String, let title = obj["thread_name"] as? String,
                seen.insert(id).inserted
            else { continue }
            entries.append(
                Entry(title: title.singleLine, date: Self.iso.date(from: obj["updated_at"] as? String ?? "")))
            if entries.count == 6 { break }
        }
        return entries
    }
    static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    static func parse(_ data: Data) -> CodexSnapshot? {
        let mark = Data("\"token_count\"".utf8)
        for line in data.split(separator: 10).reversed() where line.prefix(350).range(of: mark) != nil {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                obj["type"] as? String == "event_msg",
                let p = obj["payload"] as? [String: Any], p["type"] as? String == "token_count",
                let rates = p["rate_limits"] as? [String: Any],
                (rates["limit_id"] as? String ?? "codex") == "codex"
            else { continue }
            let quotas = ["primary", "secondary"].compactMap { key -> Quota? in
                guard let rate = rates[key] as? [String: Any], let used = rate["used_percent"] as? Double,
                    let minutes = rate["window_minutes"] as? Int, minutes > 0,
                    let epoch = rate["resets_at"] as? Double
                else { return nil }
                return Quota(
                    remaining: Gauge(1 - used / 100), window: minutes, reset: Date(timeIntervalSince1970: epoch))
            }
            if !quotas.isEmpty {
                let time = obj["timestamp"] as? String ?? ""
                return CodexSnapshot(
                    quotas: quotas, observed: iso.date(from: time) ?? ISO8601DateFormatter().date(from: time))
            }
        }
        return nil
    }
    mutating func read(limits: Bool) -> CodexSnapshot {
        let rows = threadIndex()
        let entries = rows.isEmpty ? fallback() : rows.map(\.0)
        guard limits else { return CodexSnapshot(items: entries) }
        let folder = root.appendingPathComponent("sessions").standardizedFileURL.path + "/"
        let files = rows.map(\.1).filter {
            $0.standardizedFileURL.path.hasPrefix(folder) && $0.pathExtension == "jsonl"
        }
        if let file = files.first,
            let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            date != modified || file != lastFile
        {
            let result = files.prefix(4).lazy.compactMap { Self.tail($0).flatMap(Self.parse) }.first
            if let result { cached = result }
            lastFile = file
            modified = date
        }
        cached.items = entries
        return cached
    }
}
extension String {
    var singleLine: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
