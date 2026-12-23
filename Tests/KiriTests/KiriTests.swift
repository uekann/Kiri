import AppKit
import SQLite3
import XCTest

@testable import Kiri

final class KiriTests: XCTestCase {
    let laptop = Display(
        id: "main", name: "Internal", frame: CGRect(x: 0, y: 0, width: 1710, height: 1107), scale: 2,
        millimeters: CGSize(width: 326.6, height: 211.4), bar: 34, builtin: true, main: true)
    let monitor = Display(
        id: "aux", name: "External", frame: CGRect(x: -1920, y: -90, width: 1920, height: 1080),
        scale: 1, millimeters: CGSize(width: 600, height: 337.5), bar: 24, builtin: false, main: false)
    func testBuiltins() throws {
        XCTAssertEqual(Layout.presets.count, 6)
        XCTAssertEqual(Storage.choices.count, 6)
        XCTAssertEqual(Kind.allCases.count, 22)
        for key in Storage.choices {
            XCTAssertNotNil(Renderer.thumbnail(key, maxPixels: 120))
        }
        for layout in Layout.presets {
            XCTAssertTrue(Storage.choices.contains(layout.wallpaper))
            for screen in [laptop, monitor] {
                let frames = layout.slots.map { $0.frame(in: layout.contentArea(screen.area)) }
                for (i, frame) in frames.enumerated() {
                    XCTAssertTrue(screen.area.contains(frame))
                    XCTAssertFalse(frames.dropFirst(i + 1).contains(where: { frame.intersects($0) }), layout.id)
                }
            }
        }
    }
    func testProfilesAndPersistence() throws {
        var draft = Project()
        XCTAssertTrue(draft.includes(laptop))
        XCTAssertFalse(draft.includes(monitor))
        draft.target = .all
        XCTAssertTrue(draft.includes(monitor))
        draft.target = .external
        XCTAssertFalse(draft.includes(laptop))
        XCTAssertTrue(draft.includes(monitor))
        draft.target = .custom
        draft.chosen = [monitor.id]
        XCTAssertFalse(draft.includes(laptop))
        XCTAssertTrue(draft.includes(monitor))
        draft.separate[monitor.id] = "orbit"
        XCTAssertEqual(draft.layout(on: monitor).id, "orbit")
        XCTAssertTrue(draft.hidePrivate)
        XCTAssertTrue(Kind.sessions.privateData)
        XCTAssertFalse(Kind.cpu.privateData)
        let original = draft.current.slots[0]
        XCTAssertTrue(draft.current.replace(original.id, with: .slack))
        XCTAssertNotEqual(draft.current.slots[0].rect.size, original.rect.size)
        XCTAssertEqual(draft.current.slots[0].id, original.id)
        let data = try JSONEncoder().encode(draft)
        XCTAssertEqual(draft, try JSONDecoder().decode(Project.self, from: data))
    }
    func testSlotBoundsAndAutoPlacement() throws {
        let r = Slot.clamped(CGRect(x: -0.7, y: 1.25, width: 1.7, height: 0.01))
        XCTAssertEqual(r, .init(x: 0, y: 0.955, width: 1, height: 0.045))
        let others = Layout.presets[0].slots
        let new = try XCTUnwrap(Slot.new(.battery, among: others))
        XCTAssertEqual(new.rect.size, others.first { $0.kind == .battery }?.rect.size)
        XCTAssertFalse(others.contains { $0.rect.intersects(new.rect) })
    }
    func testPerScreenMenuGeometry() {
        let bounds = CGRect(x: -1920, y: 90, width: 1920, height: 1080)
        let windows = [
            CGRect(x: 0, y: 0, width: 1710, height: 34), bounds, CGRect(x: -1920, y: 90, width: 1920, height: 24),
        ]
        XCTAssertEqual(Display.measure(barFrames: windows, bounds: bounds, safeTop: 0, visibleTop: 0), 24)
        XCTAssertEqual(Display.measure(barFrames: windows, bounds: laptop.frame, safeTop: 33.5, visibleTop: 0), 34)
        XCTAssertEqual(Display.measure(barFrames: [], bounds: bounds, safeTop: 0, visibleTop: 25), 25)
        XCTAssertEqual(Display.measure(barFrames: [], bounds: bounds, safeTop: 0, visibleTop: 0), 0)
        XCTAssertEqual(Display.measure(barFrames: [], bounds: bounds, safeTop: 33.5, visibleTop: 0), 34)
    }
    func testBlurUnits() {
        var effects = Effects(blur: 12)
        XCTAssertEqual(laptop.radius(effects), 24, accuracy: 0.01)
        XCTAssertEqual(
            laptop.radius(effects) / Double(laptop.height), monitor.radius(effects) / Double(monitor.height),
            accuracy: 0.0001)
        effects.physical = true
        let firstMM = laptop.radius(effects) * laptop.millimeters.height / Double(laptop.height)
        let nextMM = monitor.radius(effects) * monitor.millimeters.height / Double(monitor.height)
        XCTAssertEqual(firstMM, nextMM, accuracy: 0.0001)
        var badEDID = monitor
        badEDID.millimeters = .zero
        XCTAssertEqual(badEDID.radius(effects), 12 * 1080 / 1107, accuracy: 0.0001)
    }
    func testOutputAndBlackPixels() throws {
        var layout = Layout.presets[4]
        layout.effects = Effects(blur: 4, dim: 0, corners: 14)
        for screen in [laptop, monitor] {
            let image = try Renderer.render(layout, on: screen)
            XCTAssertEqual(image.width, screen.width)
            XCTAssertEqual(image.height, screen.height)
            let pixels = NSBitmapImageRep(cgImage: image)
            let bar = Int(screen.bar * screen.scale)
            func light(_ x: Int, _ y: Int) -> CGFloat {
                pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent ?? -1
            }
            XCTAssertEqual(light(screen.width / 2, bar - 1), 0, accuracy: 0.01)
            XCTAssertGreaterThan(light(screen.width / 2, bar), 0.5)
            XCTAssertEqual(light(0, bar), 0, accuracy: 0.01)
            XCTAssertEqual(light(0, screen.height - 1), 0, accuracy: 0.01)
            XCTAssertGreaterThan(light(screen.width / 2, screen.height - 1), 0.5)
        }
        layout.effects.blackBar = false
        layout.effects.corners = 0
        let pixels = NSBitmapImageRep(cgImage: try Renderer.render(layout, on: monitor, maxWidth: 480))
        XCTAssertGreaterThan(pixels.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 0, 0.5)
    }
    func testLimitsUseLatestCompleteEntry() throws {
        let past =
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":90,"window_minutes":300,"resets_at":1000}}}}"#
        let current =
            #"{"timestamp":"2026-12-23T12:05:06.500Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":11,"window_minutes":300,"resets_at":2000},"secondary":{"used_percent":27,"window_minutes":10080,"resets_at":5000}}}}"#
        let log = Data(([past, current, "{\"type\":\"partial"].joined(separator: "\n")).utf8)
        let snap = try XCTUnwrap(CodexReader.parse(log))
        XCTAssertNotNil(snap.observed)
        XCTAssertEqual(snap.quotas.map(\.label), ["5時間", "週間"])
        XCTAssertEqual(snap.quotas.map(\.remaining.percent), ["89%", "73%"])
        XCTAssertEqual(snap.quotas.last?.reset, Date(timeIntervalSince1970: 5000))
        XCTAssertNil(CodexReader.parse(Data()))
    }
    func testCodexReadOnlyIndex() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(
            sqlite3_exec(
                db,
                "CREATE TABLE threads (name TEXT, title TEXT, updated_at INTEGER, rollout_path TEXT, archived INTEGER); INSERT INTO threads VALUES ('Session A','body',3,'0',0), ('archived','',5,'0',1);",
                nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        var reader = CodexReader()
        reader.root = file
        XCTAssertEqual(reader.read(limits: false).items.map(\.title), ["Session A"])
    }
    func testExternalData() throws {
        let weather =
            #"{"current":{"temperature_2m":5.6,"weather_code":3},"daily":{"temperature_2m_max":[16.2,15.2],"time":["2026-12-23","2026-12-24"],"weather_code":[2,61]}}"#
        let fc = try Forecast.parse(Data(weather.utf8), city: "Test")
        XCTAssertEqual(fc.days.map(\.temperature), [6, 15])
        XCTAssertEqual(fc.days.last?.symbol, "cloud.rain.fill")
        let slack = #"{"ok":true,"messages":[{"text":"Test","ts":"100.00"}]}"#
        XCTAssertEqual(try API.slack(Data(slack.utf8)).first?.title, "Test")
        XCTAssertThrowsError(try API.slack(Data(#"{"ok":false,"error":"missing_scope"}"#.utf8)))
        let discord = #"[{"content":"Test","author":{"username":"A"},"timestamp":"2026-12-23T15:01:00.123Z"}]"#
        XCTAssertEqual(try API.discord(Data(discord.utf8)).first?.detail, "A")
        XCTAssertFalse(API.valid("a/b?query", for: .slack))
        XCTAssertTrue(API.valid("C123ABCDEF", for: .slack))
        XCTAssertTrue(API.valid("1234567890123456789", for: .discord))
        XCTAssertFalse(API.valid("12345", for: .discord))
        let media =
            #"{"type":"data","diff":false,"payload":{"title":"Track","bundleIdentifier":"com.spotify.client","playing":true,"artist":"Artist"}}"#
        XCTAssertEqual(Playback.parse(Data(media.utf8))?.source, .spotify)
        XCTAssertEqual(Playback.parse(Data(media.utf8))?.artist, "Artist")
        XCTAssertNil(Playback.parse(Data(#"{"payload":null}"#.utf8)))
    }
    func testEnergyPolicy() {
        XCTAssertTrue(Energy.auto.conserving(battery: true, lowPower: false))
        XCTAssertFalse(Energy.auto.conserving(battery: false, lowPower: false))
        XCTAssertTrue(Energy.normal.conserving(battery: false, lowPower: true))
        XCTAssertTrue(Energy.saver.conserving(battery: false, lowPower: false))
        XCTAssertEqual(Job.metrics.interval(saving: true), 30)
        XCTAssertGreaterThan(Job.weather.interval(saving: true), Job.weather.interval(saving: false))
        XCTAssertEqual(Job.minute.interval(saving: true), 60)
    }
    @MainActor func testIdleScheduling() {
        let data = LiveData()
        data.update([], options: Preferences())
        XCTAssertFalse(data.scheduled)
        data.update([.clock], options: Preferences())
        XCTAssertTrue(data.scheduled)
        data.update([], options: Preferences())
        XCTAssertFalse(data.scheduled)
    }
}

extension KiriTests {
    func testApplyAndRestoreTwoScreens() throws {
        let original = Storage.source("tide")
        let images = [laptop.id: Storage.source("mist"), monitor.id: Storage.source("grove")]
        var existing = [laptop.id: original, monitor.id: original]
        var options: [String: DesktopImages.Options] = [monitor.id: [.imageScaling: 2, .allowClipping: false]]
        var plan = Project()
        plan.target = .all
        let adapter = DesktopImages(
            read: { (existing[$0.id], options[$0.id] ?? [:]) },
            write: { d, url, prefs in
                existing[d.id] = url
                options[d.id] = prefs
            })
        let current = try adapter.apply(
            images, plan: plan, automatic: false, library: Library(), displays: [laptop, monitor], save: { _ in })
        XCTAssertEqual(existing, images)
        XCTAssertEqual(current.originals[laptop.id], original.path)
        XCTAssertEqual(current.originals[monitor.id], original.path)
        plan.target = .main
        let single = try adapter.apply(
            [laptop.id: images[laptop.id]!], plan: plan, automatic: false, library: current,
            displays: [laptop, monitor], save: { _ in })
        XCTAssertEqual(existing[monitor.id], original)
        XCTAssertEqual(existing[laptop.id], images[laptop.id])
        XCTAssertEqual(options[monitor.id]?[.imageScaling] as? Int, 2)
        XCTAssertEqual(options[monitor.id]?[.allowClipping] as? Bool, false)
        existing[laptop.id] = Storage.source("silk")
        let cleared = try adapter.apply(
            [:], plan: nil, automatic: false, library: single, displays: [laptop, monitor], save: { _ in })
        XCTAssertEqual(existing[laptop.id], Storage.source("silk"), "別のアプリが適用した画像を変更してはいけません。")
        XCTAssertTrue(cleared.managed.isEmpty)
    }
    func testFailedWallpaperUpdateRollsBack() {
        let original = Storage.source("tide")
        let images = [laptop.id: Storage.source("mist"), monitor.id: Storage.source("grove")]
        var existing = [laptop.id: original, monitor.id: original]
        let adapter = DesktopImages(
            read: { (existing[$0.id], [:]) },
            write: { d, url, _ in
                if d.id == self.monitor.id && url != original { throw KiriError("Simulated failure") }
                existing[d.id] = url
            })
        XCTAssertThrowsError(
            try adapter.apply(
                images, plan: Project(), automatic: false, library: Library(),
                displays: [laptop, monitor], save: { _ in XCTFail("Partial application") }))
        XCTAssertEqual(existing, [laptop.id: original, monitor.id: original])
    }
}
