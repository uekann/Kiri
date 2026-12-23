import AppKit
import SQLite3
import XCTest

@testable import Kiri

extension KiriTests {
    func testUnifiedWallpaperWithMainWidgets() throws {
        let screens = [monitor, laptop]
        var plan = Project()
        plan.separate = [laptop.id: "dusk", monitor.id: "cloud"]
        XCTAssertFalse(plan.showsWallpaper(monitor))
        plan.unifiesWallpaper = true
        XCTAssertEqual(screens.filter(plan.showsWallpaper).map(\.id), ["aux", "main"])
        XCTAssertEqual(screens.filter(plan.showsWidgets).map(\.id), ["main"])
        XCTAssertEqual(plan.wallpaperLayout(on: monitor, screens: screens).id, "dusk")
        XCTAssertEqual(plan.layout(on: monitor).id, "cloud")
        let preview = plan.previewLayout(on: monitor, screens: screens)
        XCTAssertEqual(preview.id, "cloud")
        XCTAssertEqual(preview.wallpaper, "summit")
        let photo = plan.current
        plan.usePhoto(from: photo, screens: screens)
        XCTAssertEqual(plan.wallpaperLayout(on: monitor, screens: screens).wallpaper, photo.wallpaper)
        XCTAssertEqual(plan.layout(on: monitor).wallpaper, "mist")
        XCTAssertEqual(plan.wallpaperLayout(on: monitor, screens: screens).effects, photo.effects)
        plan.target = .all
        XCTAssertTrue(plan.showsWidgets(monitor))
        plan.widgets = false
        XCTAssertFalse(plan.showsWidgets(laptop))
        XCTAssertTrue(plan.showsWallpaper(laptop))
        plan.unifiesWallpaper = false
        XCTAssertEqual(plan.wallpaperLayout(on: monitor, screens: screens).id, "cloud")
        plan.wallpaper = false
        XCTAssertFalse(plan.showsWallpaper(laptop))
        XCTAssertFalse(plan.showsWallpaper(monitor))
    }
    func testInsetsPreserveCustomPlacementAndRoundTrip() throws {
        for var layout in Layout.presets {
            let slots = layout.slots
            XCTAssertEqual(layout.margin, 0.07)
            for screen in [laptop, monitor] {
                let bounds = screen.area
                let inset = layout.contentArea(bounds)
                XCTAssertEqual(inset.width, 0.86 * bounds.width, accuracy: 0.001)
                XCTAssertEqual(inset.height, 0.86 * bounds.height, accuracy: 0.001)
                for slot in layout.slots { XCTAssertTrue(inset.contains(slot.frame(in: inset))) }
            }
            layout.id = UUID().uuidString
            XCTAssertEqual(layout.margin, 0)
            layout.margin = 1
            XCTAssertEqual(layout.margin, 0.2)
            layout.margin = 0.08
            let restored = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
            XCTAssertEqual(restored.slots, slots)
            XCTAssertEqual(restored.margin, 0.08)
            layout.margin = 0
            XCTAssertEqual(layout.contentArea(laptop.area), laptop.area)
        }
    }
    func testGoogleSourceRestrictions() throws {
        let valid = "https://calendar.google.com/calendar/ical/team%40gmail.com/private-abcdef/basic.ics"
        XCTAssertEqual(try GoogleCalendar.url(" " + valid + "\n").absoluteString, valid)
        for bad in [
            "http://calendar.google.com", "https://calendar.google.com.invalid", "https://user@calendar.google.com",
            "https://calendar.google.com:1234",
        ] {
            XCTAssertThrowsError(
                try GoogleCalendar.url(valid.replacingOccurrences(of: "https://calendar.google.com", with: bad)))
        }
        XCTAssertThrowsError(try GoogleCalendar.url(valid + "?secret"))
        XCTAssertThrowsError(
            try GoogleCalendar.url(valid.replacingOccurrences(of: "team%40gmail.com", with: "%2e%2e")))
        XCTAssertThrowsError(try GoogleFeed(Data("<html>Sign in</html>".utf8)))
        let source = CalendarSource(name: "仕事")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(source), as: UTF8.self).contains("private-"))
    }
    func testGoogleCalendarExceptionsAndDates() throws {
        let text = #"""
            BEGIN:VCALENDAR
            X-WR-CALNAME:仕事
            X-WR-TIMEZONE:Asia/Tokyo
            BEGIN:VEVENT
            UID:a
            DTSTART;TZID=Asia/Tokyo:20261222T120000
            DURATION:PT1H
            RRULE:FREQ=DAILY;COUNT=6
            EXDATE;TZID=Asia/Tokyo:20261224T120000
            SUMMARY:定例\, ミー
             ティング
            END:VEVENT
            BEGIN:VEVENT
            UID:a
            RECURRENCE-ID;TZID=Asia/Tokyo:20261225T120000
            DTSTART:20261225T073000Z
            DTEND:20261225T083000Z
            SUMMARY:午後に変更
            END:VEVENT
            BEGIN:VEVENT
            UID:a
            RECURRENCE-ID:20261226T030000Z
            STATUS:CANCELLED
            END:VEVENT
            BEGIN:VEVENT
            UID:b
            DTSTART;VALUE=DATE:20261230
            DTEND;VALUE=DATE:20270101
            SUMMARY:休暇
            END:VEVENT
            BEGIN:VEVENT
            UID:old
            DTSTART:20250110T030000Z
            SUMMARY:過去
            END:VEVENT
            END:VCALENDAR
            """#
        let feed = try GoogleFeed(Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8))
        XCTAssertEqual(feed.name, "仕事")
        let iso = ISO8601DateFormatter()
        let now = try XCTUnwrap(iso.date(from: "2026-12-23T03:30:00Z"))
        let entries = feed.upcoming(now: now)
        if #available(macOS 15, *) {
            XCTAssertEqual(entries.map(\.title), ["定例, ミーティング", "午後に変更", "定例, ミーティング", "休暇"])
            XCTAssertEqual(entries.first?.endDate, iso.date(from: "2026-12-23T04:00:00Z"))
            XCTAssertEqual(
                entries.first(where: { $0.title == "午後に変更" })?.date, iso.date(from: "2026-12-25T07:30:00Z"))
        }
        XCTAssertEqual(entries.last?.detail, "終日")
        XCTAssertEqual(entries.last?.date.map { Calendar.current.component(.day, from: $0) }, 30)
        XCTAssertEqual(entries.last?.endDate.map { Calendar.current.component(.day, from: $0) }, 1)
    }
    func testChatWithoutBots() throws {
        var preferences = Preferences()
        XCTAssertEqual(preferences.mode(.slack), .local)
        XCTAssertEqual(preferences.mode(.discord), .local)
        preferences.slack = "C123456"
        XCTAssertEqual(preferences.mode(.slack), .api)
        preferences.setMode(.local, for: .slack)
        preferences.setMode(.off, for: .discord)
        XCTAssertEqual(preferences.mode(.slack), .local)
        XCTAssertEqual(preferences.mode(.discord), .off)
        let targets: Set<Kind> = [.slack, .discord]
        let stacked = Banner.parse(description: "Slack, #一般, 開始します, stacked", labels: [], lines: [], targets: targets)
        XCTAssertEqual(stacked?.detail, "開始します")
        let banner = Banner.parse(description: "Discord、部屋、テスト", labels: [], lines: ["部屋", "テスト"], targets: targets)
        XCTAssertEqual(banner?.title, "部屋")
        XCTAssertNil(
            Banner.parse(description: "Mail, Slack, 本文", labels: [], lines: ["Slack", "本文"], targets: targets))
        let notice = try XCTUnwrap(Banner.parse(labels: ["Slack"], lines: ["#雑談", "新しいお知らせ"], targets: targets))
        XCTAssertEqual(notice.title, "#雑談")
        XCTAssertEqual(notice.detail, "新しいお知らせ")
        XCTAssertEqual(Banner.parse(labels: [], lines: ["DISCORD", "Kiri"], targets: targets)?.kind, .discord)
        XCTAssertNil(Banner.parse(labels: ["メール"], lines: ["件名", "Slack", "本文"], targets: targets))
        XCTAssertNil(Banner.parse(labels: ["Slack", "Discord"], lines: ["別の通知"], targets: targets))
        XCTAssertNil(Banner.parse(labels: ["Slack"], lines: ["本文"], targets: [.discord]))
        let now = Date()
        let first = notice.inserting(into: [], at: now)
        XCTAssertEqual(notice.inserting(into: first, at: now.addingTimeInterval(5)), first)
        XCTAssertEqual(notice.inserting(into: first, at: now.addingTimeInterval(3601)).count, 1)
    }
    func testLivePublicGoogleCalendar() async throws {
        guard ProcessInfo.processInfo.environment["KIRI_LIVE_TESTS"] == "1" else {
            throw XCTSkip("明示した場合のみ公開カレンダーに接続します。")
        }
        let url = try GoogleCalendar.url(
            "https://calendar.google.com/calendar/ical/ja.japanese%23holiday%40group.v.calendar.google.com/public/basic.ics"
        )
        let (data, _) = try await API.shared.calendar(url, previousETag: nil)
        let feed = try GoogleFeed(XCTUnwrap(data))
        XCTAssertGreaterThan(feed.events.count, 10)
        let january = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
        let entries = feed.upcoming(now: january)
        XCTAssertFalse(entries.isEmpty)
        XCTAssertEqual(entries.first?.detail, "終日")
    }
}

extension KiriTests {
    func temporaryHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
    func testClaudeStatusAndReversibleSetup() throws {
        let home = try temporaryHome()
        let now = Date(timeIntervalSince1970: 1600)
        let data = Data(
            #"{"session_id":"do-not-copy","rate_limits":{"five_hour":{"used_percentage":14,"resets_at":2000},"seven_day":{"used_percentage":40,"resets_at":7000}}}"#
                .utf8)
        let values = ClaudeStatus.parse(data, now: now)
        XCTAssertEqual(values.map { $0.remaining(at: now) }, ["86%", "60%"])
        XCTAssertEqual(values.first?.remaining(at: now.addingTimeInterval(500)), "—")
        XCTAssertTrue(ClaudeStatus.parse(Data("{}".utf8), now: now).isEmpty)
        let stored = try JSONEncoder().encode(values)
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("do-not-copy"))
        let status = home.appendingPathComponent("limits.json")
        try stored.write(to: status)
        var reader = ClaudeReader()
        reader.home = home
        XCTAssertEqual(reader.limits(now: now, file: status), values)
        XCTAssertTrue(reader.limits(now: now.addingTimeInterval(6000), file: status).isEmpty)
        var bridge = ClaudeStatus()
        bridge.settings = home.appendingPathComponent("settings.json")
        bridge.restore = home.appendingPathComponent("restore")
        bridge.program = home.appendingPathComponent("App's Folder/Kiri")
        let original = Data(
            #"{"locale":"ja","statusLine":{"type":"command","command":"my-program --flag","padding":2}}"#.utf8)
        try original.write(to: bridge.settings)
        try bridge.configure(enable: true)
        XCTAssertTrue(bridge.installed)
        XCTAssertThrowsError(try bridge.configure(enable: true))
        let contents = try String(contentsOf: bridge.settings)
        XCTAssertTrue(contents.contains("--kiri-claude-forward"))
        XCTAssertTrue(contents.contains("my-program --flag"))
        XCTAssertTrue(contents.contains("padding"))
        try bridge.configure(enable: false)
        let prior = try JSONSerialization.jsonObject(with: original) as? NSDictionary
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: bridge.settings)) as? NSDictionary
        XCTAssertEqual(prior, restored)
        XCTAssertFalse(bridge.installed)
        try bridge.configure(enable: true)
        try original.write(to: bridge.settings)
        XCTAssertThrowsError(try bridge.configure(enable: false))
        XCTAssertEqual(try Data(contentsOf: bridge.settings), original)
    }
    func testAgentTitlesAndDesktopUsage() throws {
        let home = try temporaryHome()
        let code = home.appendingPathComponent(".claude/projects/Example")
        let desktop = home.appendingPathComponent("Library/Application Support/Claude")
        let sessions = desktop.appendingPathComponent("claude-code-sessions/one/two")
        let gravity = home.appendingPathComponent(".gemini/antigravity")
        for folder in [code, sessions, gravity] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let log = #"{"type":"ai-title","aiTitle":"タイトル"}"# + "\n" + #"{"type":"user","message":"private message"}"#
        try Data(log.utf8).write(to: code.appendingPathComponent("one.jsonl"))
        try Data(#"{"sessionId":"two","title":"デスクトップ","lastActivityAt":1000}"#.utf8).write(
            to: sessions.appendingPathComponent("two.json"))
        var reader = ClaudeReader()
        reader.home = home
        XCTAssertEqual(reader.sessions().map(\.title), ["タイトル", "デスクトップ"])
        let cache = Data(#"{"samples":[{"t":1600000000000,"u":{"fh":30,"sd":2}}]}"#.utf8)
        try cache.write(to: desktop.appendingPathComponent("plan-usage-history.json"))
        let now = Date(timeIntervalSince1970: 1_600_000_010)
        XCTAssertEqual(reader.limits(now: now, file: code).map { $0.remaining(at: now) }, ["70%", "98%"])
        XCTAssertTrue(reader.limits(now: now.addingTimeInterval(3600), file: code).isEmpty)
        var database: OpaquePointer?
        let path = gravity.appendingPathComponent("conversation_summaries.db").path
        XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK)
        let sql = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE conversation_summaries(conversation_id TEXT, title TEXT, last_modified_time TEXT,nesting_depth INTEGER);
            INSERT INTO conversation_summaries VALUES ('a','Project','2026-12-23T05:04:03Z',0),('b','Subtask','2026-12-23T05:04:03Z',1);
            """
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_wal_checkpoint_v2(database, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(database), SQLITE_OK)
        // macOS may keep empty WAL files even after a checkpoint. Model an offline database with no sidecars.
        for suffix in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
            try FileManager.default.removeItem(atPath: path + suffix)
        }
        var gravityReader = GravityReader()
        gravityReader.home = home
        XCTAssertEqual(gravityReader.sessions().map(\.title), ["Project"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + "-wal"))
    }
    func testAntigravityLimits() throws {
        let json =
            #"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.95,"reset_time":"2026-12-31T00:00:00Z"}]},{"name":"Claude and GPT models","buckets":[{"window":"5h","remaining_fraction":0.0,"reset_time":"2026-12-24T00:00:00Z"}]}]}}}"#
        let now = ISO8601DateFormatter().date(from: "2026-12-23T15:00:00Z")!
        let values = GravityReader.parse(Data(json.utf8), now: now)
        XCTAssertEqual(values.map(\.name), ["Gemini 週間", "Claude/GPT 5h"])
        XCTAssertEqual(values.map { $0.remaining(at: now) }, ["95%", "0%"])
        XCTAssertEqual(values.last?.remaining(at: now.addingTimeInterval(86400)), "—")
        XCTAssertThrowsError(try GravityReader.arguments(version: "1.1.10"))
        XCTAssertEqual(try GravityReader.arguments(version: "agy 1.4.12")[1], "/usage")
        XCTAssertEqual(try GravityReader.arguments(version: "1.5.22"), ["usage", "--json"])
        XCTAssertEqual(Job.gravityLimits.interval(saving: true), 1800)
    }
}

extension KiriTests {
    func testExistingProjectsKeepTheirPhotosAndSelections() throws {
        var saved = Project()
        saved.selected = "dusk"
        saved.current.wallpaper = "custom-photo.png"
        saved.current.effects.blur = 7
        saved.layouts.removeAll { $0.id == "lamplight" }
        let original = saved.current
        let before = saved.layouts
        saved.addMissingPresets()
        saved.addMissingPresets()
        XCTAssertEqual(saved.current, original)
        XCTAssertEqual(Array(saved.layouts.prefix(before.count)), before)
        XCTAssertEqual(saved.layouts.count, 6)
        XCTAssertEqual(
            saved.layouts.last?.slots.map(\.kind),
            [.clock, .sessions, .claudeSessions, .gravitySessions, .limits, .claudeLimits, .gravityLimits])
        XCTAssertTrue(Kind.gravitySessions.privateData)
        XCTAssertTrue(Kind.claudeSessions.privateData)
    }
}

extension KiriTests {
    /// Render entirely in memory. Never change the active wallpaper or require screenshots.
    @MainActor func testConnectedDisplaysWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["KIRI_DISPLAY_TESTS"] == "1" else {
            throw XCTSkip("実機での複数画面テストは明示的に有効にしてください。")
        }
        let screens = Display.connected()
        XCTAssertGreaterThan(screens.count, 1)
        var project = Project()
        project.selected = "cloud"
        project.unifiesWallpaper = true
        XCTAssertEqual(screens.filter(project.showsWidgets).count, 1)
        let layout = project.current
        for display in screens {
            try autoreleasepool {
                let view = project.previewLayout(on: display, screens: screens)
                XCTAssertTrue(project.showsWallpaper(display))
                XCTAssertEqual(project.showsWidgets(display), display.main)
                XCTAssertEqual(view.wallpaper, layout.wallpaper)
                let bitmap = NSBitmapImageRep(cgImage: try Renderer.render(view, on: display))
                let boundary = Int((display.bar * display.scale).rounded())
                let middle = display.width / 2
                XCTAssertEqual(bitmap.pixelsWide, display.width)
                XCTAssertEqual(bitmap.pixelsHigh, display.height)
                if boundary > 0 {
                    let lastBlack = try XCTUnwrap(bitmap.colorAt(x: middle, y: boundary - 1)?.usingColorSpace(.sRGB))
                    XCTAssertLessThan(lastBlack.brightnessComponent, 0.01)
                }
                let firstPhoto = try XCTUnwrap(bitmap.colorAt(x: middle, y: boundary)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(firstPhoto.brightnessComponent, 0.1)
                print("Display \(display.width) × \(display.height), bar \(boundary) px, widgets \(display.main)")
            }
        }
    }
    func testInstalledAgentReadersWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["KIRI_AGENT_TESTS"] == "1" else {
            throw XCTSkip("実機のセッションと agy の残量取得は明示的に有効にしてください。")
        }
        let claude = ClaudeReader().sessions()
        let gravity = GravityReader().sessions()
        let buckets = try GravityReader().limits()
        XCTAssertGreaterThan(claude.count, 0)
        XCTAssertGreaterThan(gravity.count, 0)
        XCTAssertGreaterThan(buckets.count, 0)
        XCTAssertTrue(buckets.allSatisfy { $0.fraction != nil || $0.count != nil })
        print("Claude sessions \(claude.count), Antigravity sessions \(gravity.count), buckets \(buckets.count)")
    }
}
