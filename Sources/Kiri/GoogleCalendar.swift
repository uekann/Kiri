import Foundation

extension CalendarSource {
    var account: String { "google.ical." + id.uuidString }
}

/// The URL itself grants access. Only the opaque Keychain identifier and display label go in Settings.json.
actor GoogleCalendar {
    private struct Cache {
        var tag: String?
        var fetched: Date
        var entries: [Entry]
    }
    private var cache: [UUID: Cache] = [:]
    static func url(_ raw: String) throws -> URL {
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            c.scheme == "https", c.host == "calendar.google.com", c.port == nil, c.user == nil, c.password == nil,
            c.query == nil, c.fragment == nil,
            c.percentEncodedPath.range(
                of: #"^/calendar/ical/[^/]+/(?:private-[A-Za-z0-9_-]+|public)/basic\.ics$"#,
                options: .regularExpression) != nil,
            !c.path.contains("/../"), !c.path.contains("/./"), c.path.split(separator: "/").count == 5,
            let url = c.url
        else {
            throw KiriError("Google カレンダーの「iCal 形式の非公開 URL」または公開 URL を入力してください。")
        }
        return url
    }
    func connect(_ input: String, name: String, existing: [CalendarSource]) async throws -> CalendarSource {
        let url = try Self.url(input)
        for source in existing where (try? Secrets.read(account: source.account)) == url.absoluteString {
            throw KiriError("このカレンダーは追加済みです。")
        }
        let result: (Data?, String?)
        do { result = try await API.shared.calendar(url, previousETag: nil) } catch {
            throw KiriError("Google に接続できませんでした。URL と共有設定をご確認ください。")
        }
        guard let data = result.0 else { throw KiriError("カレンダーを取得できませんでした。") }
        let feed = try GoogleFeed(data)
        let label = name.singleLine.isEmpty ? feed.name : name.singleLine
        let source = CalendarSource(name: String(label.prefix(64)))
        let now = Date()
        let entries = feed.upcoming(now: now)
        try Task.checkCancellation()
        try Secrets.save(url.absoluteString, account: source.account)
        cache[source.id] = Cache(tag: result.1, fetched: now, entries: entries)
        return source
    }
    func remove(_ source: CalendarSource) throws {
        try Secrets.save("", account: source.account)
        cache[source.id] = nil
    }
    func events(_ sources: [CalendarSource], force: Bool) async throws -> ([Entry], Bool) {
        var all = [Entry]()
        var failed = false
        let now = Date()
        for source in sources where source.enabled {
            try Task.checkCancellation()
            let previous = cache[source.id]
            do {
                if force || now.timeIntervalSince(previous?.fetched ?? .distantPast) >= 240 {
                    let url = try Self.url(Secrets.read(account: source.account))
                    let fresh = previous.map { Calendar.current.isDate($0.fetched, inSameDayAs: now) } ?? false
                    let (data, tag) = try await API.shared.calendar(url, previousETag: fresh ? previous?.tag : nil)
                    try Task.checkCancellation()
                    if let data {
                        let entries = try GoogleFeed(data).upcoming(now: now)
                        cache[source.id] = Cache(tag: tag, fetched: now, entries: entries)
                    } else {
                        cache[source.id]?.fetched = now
                    }
                }
            } catch {
                try Task.checkCancellation()
                failed = true
            }
            all += cache[source.id]?.entries.filter { ($0.endDate ?? .distantPast) > now } ?? []
        }
        if failed && all.isEmpty { throw KiriError("Google カレンダーに接続できませんでした") }
        return (all.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }, failed)
    }
}

/// Google Calendar's read-only iCalendar export. No access to the system calendar database.
struct GoogleFeed {
    struct Field {
        var value: String
        var zone: TimeZone?
        var allDay: Bool
        func date(_ text: String? = nil, defaultZone: TimeZone) -> Date? {
            let v = text ?? value
            guard v.count == 8 || v.count == 15 || v.count == 16 else { return nil }
            let part = Array(v.utf8)
            func number(_ range: Range<Int>) -> Int? { Int(String(decoding: part[range], as: UTF8.self)) }
            guard part.count == v.count, let year = number(0..<4), let month = number(4..<6), let day = number(6..<8)
            else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = v.hasSuffix("Z") ? TimeZone(secondsFromGMT: 0)! : zone ?? defaultZone
            var comps = DateComponents(year: year, month: month, day: day)
            if v.count > 8 {
                guard part[8] == 84, let h = number(9..<11), let m = number(11..<13), let s = number(13..<15) else {
                    return nil
                }
                comps.hour = h
                comps.minute = m
                comps.second = s
            }
            return cal.date(from: comps)
        }
    }
    typealias Event = [String: [Field]]
    var name = "Google カレンダー"
    var zone = TimeZone.current
    var events = [Event]()
    static func unescape(_ text: String) -> String {
        var result = ""
        var slash = false
        for c in text {
            if slash {
                result.append(c == "n" || c == "N" ? " " : c)
                slash = false
            } else if c == "\\" {
                slash = true
            } else {
                result.append(c)
            }
        }
        return result.singleLine
    }
    init(_ data: Data) throws {
        guard let string = String(data: data, encoding: .utf8), string.contains("BEGIN:VCALENDAR"),
            string.contains("END:VCALENDAR")
        else { throw KiriError("Google カレンダーのデータを確認できませんでした。") }
        let lines = string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")
        var event: Event?
        var nested = false
        let wanted: Set<String> = [
            "DTSTART", "DTEND", "SUMMARY", "UID", "RRULE", "RDATE", "EXDATE", "RECURRENCE-ID", "STATUS", "DURATION",
        ]
        for line in lines.split(separator: "\n") {
            if line == "BEGIN:VEVENT" {
                event = [:]
                nested = false
                continue
            }
            if line == "END:VEVENT" {
                if let event { events.append(event) }
                event = nil
                continue
            }
            if line.hasPrefix("BEGIN:") {
                nested = event != nil
                continue
            }
            if line.hasPrefix("END:") {
                nested = false
                continue
            }
            guard !nested, let sep = line.firstIndex(of: ":") else { continue }
            let header = line[..<sep].split(separator: ";")
            guard let head = header.first else { continue }
            let key = String(head)
            if event == nil {
                if key == "X-WR-CALNAME" { name = Self.unescape(String(line[line.index(after: sep)...])) }
                if key == "X-WR-TIMEZONE", let tz = TimeZone(identifier: String(line[line.index(after: sep)...])) {
                    zone = tz
                }
                continue
            }
            guard wanted.contains(key) else { continue }
            let value = String(line[line.index(after: sep)...])
            let tz = header.first { $0.hasPrefix("TZID=") }.flatMap {
                TimeZone(identifier: String($0.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            }
            let field = Field(value: value, zone: tz, allDay: header.contains("VALUE=DATE") || value.count == 8)
            event?[key, default: []].append(field)
        }
    }
    func upcoming(now: Date, days: Int = 15) -> [Entry] {
        let end = Calendar.current.date(byAdding: .day, value: days, to: now)!
        var exceptions: [String: Set<Date>] = [:]
        for event in events {
            if let id = event["UID"]?.first?.value, let field = event["RECURRENCE-ID"]?.first,
                let date = field.date(defaultZone: field.allDay ? .current : zone)
            {
                exceptions[id, default: []].insert(date)
            }
        }
        var result = [Entry]()
        for event in events {
            guard event["STATUS"]?.first?.value != "CANCELLED", let field = event["DTSTART"]?.first else { continue }
            let tz: TimeZone =
                field.allDay
                ? .current : (field.value.hasSuffix("Z") ? TimeZone(secondsFromGMT: 0)! : field.zone ?? zone)
            guard let start = field.date(defaultZone: tz), start < end else { continue }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let finish = event["DTEND"]?.first?.date(defaultZone: tz)
            let span =
                field.allDay ? max(1, cal.dateComponents([.day], from: start, to: finish ?? start).day ?? 1) : 0
            let duration = max(
                1,
                finish?.timeIntervalSince(start) ?? Self.duration(event["DURATION"]?.first?.value)
                    ?? (field.allDay ? 86400 : 1))
            var starts: Set<Date> = [start]
            let id = event["UID"]?.first?.value ?? ""
            let isOverride = event["RECURRENCE-ID"] != nil
            var excluded = isOverride ? Set<Date>() : exceptions[id] ?? []
            for key in ["RDATE", "EXDATE"] {
                for item in event[key] ?? [] {
                    for stamp in item.value.split(separator: ",") {
                        if let date = item.date(String(stamp), defaultZone: tz) {
                            if key == "RDATE" { starts.insert(date) } else { excluded.insert(date) }
                        }
                    }
                }
            }
            if #available(macOS 15, *), let rule = event["RRULE"]?.first?.value,
                let recurrence = Self.recurrence(rule, calendar: cal)
            {
                // Foundation counts COUNT from the lower bound passed to recurrences.
                let after = now.addingTimeInterval(-duration - 3600)
                let lower = rule.contains("COUNT=") ? start : max(start, after)
                let occurrences = recurrence.recurrences(of: start, in: lower..<end)
                starts.formUnion(occurrences.lazy.filter { $0 >= after }.prefix(1024))
            }
            for date in starts where date < end && !excluded.contains(date) {
                let stop =
                    field.allDay
                    ? cal.date(byAdding: .day, value: span, to: date)! : date.addingTimeInterval(duration)
                guard stop > now else { continue }
                let title = Self.unescape(event["SUMMARY"]?.first?.value ?? "予定")
                result.append(Entry(title: title, detail: field.allDay ? "終日" : "", date: date, endDate: stop))
            }
        }
        return result.sorted { $0.date! < $1.date! }
    }
    static func duration(_ value: String?) -> TimeInterval? {
        guard let value, value.first == "P" else { return nil }
        var total = 0.0
        var n = 0.0
        for c in value {
            if let d = c.wholeNumberValue {
                n = n * 10 + Double(d)
            } else if let factor = ["D": 86400.0, "H": 3600, "M": 60, "S": 1, "W": 604800][String(c)] {
                total += n * factor
                n = 0
            }
        }
        return total.isFinite && total > 0 && total < 31_536_000 ? total : nil
    }
    @available(macOS 15, *)
    static func recurrence(_ value: String, calendar: Calendar) -> Calendar.RecurrenceRule? {
        typealias Rule = Calendar.RecurrenceRule
        var options = [String: String]()
        for part in value.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { options[String(pair[0])] = String(pair[1]) }
        }
        let freq: [String: Rule.Frequency] = [
            "YEARLY": .yearly, "MONTHLY": .monthly, "WEEKLY": .weekly, "DAILY": .daily, "HOURLY": .hourly,
        ]
        guard let frequency = freq[options["FREQ"] ?? ""] else { return nil }
        let interval = Int(options["INTERVAL"] ?? "1") ?? 1
        guard (1...10000).contains(interval) else { return nil }
        var cal = calendar
        let keys = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        cal.firstWeekday = (keys.firstIndex(of: options["WKST"] ?? "MO") ?? 1) + 1
        let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        let byDays: [Rule.Weekday] = (options["BYDAY"] ?? "").split(separator: ",").compactMap { v in
            guard let pos = keys.firstIndex(of: String(v.suffix(2))) else { return nil }
            if let nth = Int(v.dropLast(2)), (-53...53).contains(nth), nth != 0 { return .nth(nth, weekdays[pos]) }
            return .every(weekdays[pos])
        }
        func numbers(_ key: String, _ range: ClosedRange<Int>) -> [Int] {
            (options[key] ?? "").split(separator: ",").compactMap { Int($0) }.filter { range.contains($0) && $0 != 0 }
        }
        var stop = Rule.End.never
        if let n = Int(options["COUNT"] ?? ""), n > 0 { stop = .afterOccurrences(min(n, 100000)) }
        if let until = options["UNTIL"],
            let limit = Field(value: until, zone: cal.timeZone, allDay: false).date(defaultZone: cal.timeZone)
        {
            stop = .afterDate(limit.addingTimeInterval(until.count == 8 ? 86399 : 0))
        }
        return Rule(
            calendar: cal, frequency: frequency, interval: interval, end: stop,
            months: numbers("BYMONTH", 1...12).map { Rule.Month($0) },
            daysOfTheMonth: numbers("BYMONTHDAY", -31...31),
            weekdays: byDays, setPositions: numbers("BYSETPOS", -366...366))
    }
}
