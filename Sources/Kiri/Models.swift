import CoreGraphics
import Foundation

enum Kind: String, CaseIterable, Codable, Identifiable {
    case clock, weather, month, agenda, playing, spotify, music, battery, network
    case cpu, memory, disk, system, sessions, limits, mail, slack, discord
    case claudeSessions, claudeLimits, gravitySessions, gravityLimits
    var id: String { rawValue }
    var title: String { info.0 }
    var symbol: String { info.1 }
    var info: (String, String) {
        switch self {
        case .clock: return ("時計と日付", "clock")
        case .weather: return ("週間天気", "cloud.sun")
        case .month: return ("月間カレンダー", "calendar")
        case .agenda: return ("直近の予定", "calendar.badge.clock")
        case .playing: return ("再生中", "waveform")
        case .spotify: return ("Spotify", "music.note.list")
        case .music: return ("Apple Music", "music.note")
        case .battery: return ("バッテリー", "battery.75percent")
        case .network: return ("通信速度", "arrow.up.arrow.down")
        case .cpu: return ("CPU", "cpu")
        case .memory: return ("メモリ", "memorychip")
        case .disk: return ("ストレージ", "internaldrive")
        case .system: return ("システム概要", "desktopcomputer")
        case .sessions: return ("Codex セッション", "terminal")
        case .limits: return ("Codex 残量", "gauge.with.dots.needle.67percent")
        case .claudeSessions: return ("Claude セッション", "text.bubble")
        case .claudeLimits: return ("Claude 残量", "gauge.with.dots.needle.50percent")
        case .gravitySessions: return ("Antigravity セッション", "sparkles")
        case .gravityLimits: return ("Antigravity 残量", "chart.bar.fill")
        case .mail: return ("最近のメール", "envelope")
        case .slack: return ("Slack", "number")
        case .discord: return ("Discord", "bubble.left.and.bubble.right")
        }
    }
    var privateData: Bool {
        [.mail, .slack, .discord, .agenda, .sessions, .claudeSessions, .gravitySessions].contains(self)
    }
}

struct Slot: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: Kind
    var rect: CGRect
    var anchor: CGPoint?
    var rememberedSizes: [String: CGSize]?
    init(_ kind: Kind, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.kind = kind
        rect = CGRect(x: x, y: y, width: w, height: h)
    }
    func frame(in area: CGRect) -> CGRect {
        CGRect(
            x: area.minX + area.width * rect.minX, y: area.minY + area.height * rect.minY,
            width: area.width * rect.width, height: area.height * rect.height)
    }
    static func clamped(_ r: CGRect) -> CGRect {
        let width = max(0.08, min(r.width, 1))
        let height = max(0.045, min(r.height, 1))
        return CGRect(
            x: max(0, min(1 - width, r.minX)), y: max(0, min(1 - height, r.minY)), width: width, height: height)
    }
    static func new(_ kind: Kind, among others: [Slot]) -> Slot? {
        let center = CGPoint(x: 0.5, y: 0.5)
        if let matching = matchingSize(for: kind, near: center, among: others) {
            guard let rect = fitted(size: matching, at: center, avoiding: others.map(\.rect), allowShrink: false)
            else { return nil }
            return Slot(kind, rect.minX, rect.minY, rect.width, rect.height)
        }
        let dims = kind.sizing.preferred
        let size = (dims.width, dims.height)
        var best = Slot(kind, 0.03, 0.03, size.0, size.1)
        var score = Double.infinity
        for y in stride(from: 0.03, through: 0.98 - size.1, by: 0.025) {
            for x in stride(from: 0.03, through: 0.98 - size.0, by: 0.025) {
                let candidate = CGRect(x: x, y: y, width: size.0, height: size.1)
                let cost =
                    others.reduce(0.0) { sum, slot in
                        let i = slot.rect.insetBy(dx: -0.008, dy: -0.01).intersection(candidate)
                        return sum + (i.isNull ? 0 : i.width * i.height * 10000)
                    } + hypot(candidate.midX - 0.5, candidate.midY - 0.5)
                if cost < score {
                    best.rect = candidate
                    score = cost
                }
            }
        }
        return best
    }
}

struct Effects: Codable, Equatable {
    var blur: Double = 9
    var dim: Double = 0.18
    var corners: Double = 14
    var blackBar = true
    var physical = false
}

struct Theme: Codable, Equatable {
    var ink = false
    var accent: Int = 0xFFD052
    var panels: Double = 0
    var thinClock = false
    var japanese = false
}

struct Layout: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var wallpaper: String
    var effects: Effects
    var theme: Theme
    var slots: [Slot]
    // Optional fields preserve previously saved slot IDs, coordinates and custom photos.
    var edgeInset: Double?
    var margin: Double {
        get { min(0.20, max(0, edgeInset ?? (builtin ? 0.07 : 0))) }
        set { edgeInset = min(0.20, max(0, newValue)) }
    }
    func contentArea(_ bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: bounds.width * margin, dy: bounds.height * margin)
    }
    var builtin: Bool { Self.presets.contains { $0.id == id } }

    static let presets = [
        Layout(
            id: "garden", name: "木漏れ日", wallpaper: "grove", effects: Effects(blur: 6, dim: 0.17), theme: Theme(),
            slots: [
                Slot(.weather, 0.34, 0.13, 0.32, 0.16),
                Slot(.clock, 0.325, 0.345, 0.35, 0.225),
                Slot(.month, 0.411, 0.60, 0.178, 0.27),
                Slot(.playing, 0.145, 0.345, 0.166, 0.262),
                Slot(.network, 0.145, 0.63, 0.166, 0.08),
                Slot(.battery, 0.145, 0.735, 0.166, 0.07),
                Slot(.memory, 0.677, 0.345, 0.183, 0.063),
                Slot(.cpu, 0.677, 0.415, 0.183, 0.063),
                Slot(.limits, 0.677, 0.516, 0.183, 0.153),
                Slot(.disk, 0.677, 0.706, 0.183, 0.09),
            ]),
        Layout(
            id: "coast", name: "潮騒", wallpaper: "tide", effects: Effects(blur: 1, dim: 0.16),
            theme: Theme(accent: 0x80EADB, panels: 0.33),
            slots: [
                Slot(.clock, 0.064, 0.11, 0.36, 0.215),
                Slot(.agenda, 0.064, 0.35, 0.36, 0.28),
                Slot(.weather, 0.064, 0.66, 0.36, 0.18),
                Slot(.playing, 0.734, 0.11, 0.201, 0.26),
                Slot(.system, 0.734, 0.398, 0.201, 0.21),
            ]),
        Layout(
            id: "dusk", name: "夕凪", wallpaper: "summit", effects: Effects(blur: 0, dim: 0.12),
            theme: Theme(accent: 0xFFD2C2, thinClock: true),
            slots: [
                Slot(.clock, 0.07, 0.13, 0.39, 0.25),
                Slot(.weather, 0.094, 0.425, 0.342, 0.142),
                Slot(.playing, 0.095, 0.752, 0.34, 0.125),
            ]),
        Layout(
            id: "orbit", name: "夜更け", wallpaper: "eclipse", effects: Effects(blur: 1, dim: 0.17),
            theme: Theme(accent: 0xB9B7FF, panels: 0.30),
            slots: [
                Slot(.clock, 0.065, 0.105, 0.3, 0.215), Slot(.agenda, 0.065, 0.345, 0.30, 0.265),
                Slot(.playing, 0.065, 0.635, 0.30, 0.187), Slot(.sessions, 0.382, 0.105, 0.292, 0.275),
                Slot(.limits, 0.382, 0.404, 0.292, 0.206), Slot(.system, 0.692, 0.105, 0.24, 0.275),
                Slot(.battery, 0.692, 0.404, 0.24, 0.096), Slot(.network, 0.692, 0.514, 0.24, 0.096),
            ]),
        Layout(
            id: "cloud", name: "薄明", wallpaper: "mist", effects: Effects(blur: 5, dim: 0.0),
            theme: Theme(ink: true, accent: 0x5040A8, panels: 0.34, thinClock: true, japanese: true),
            slots: [
                Slot(.clock, 0.315, 0.095, 0.37, 0.245), Slot(.month, 0.13, 0.419, 0.217, 0.362),
                Slot(.agenda, 0.365, 0.419, 0.29, 0.362), Slot(.mail, 0.673, 0.419, 0.21, 0.362),
            ]),
        Layout(
            id: "lamplight", name: "灯火", wallpaper: "silk", effects: Effects(blur: 4, dim: 0.21),
            theme: Theme(accent: 0xFFD596, panels: 0.37, thinClock: true),
            slots: [
                Slot(.clock, 0.325, 0.055, 0.35, 0.22),
                Slot(.sessions, 0.055, 0.325, 0.284, 0.265),
                Slot(.claudeSessions, 0.358, 0.325, 0.284, 0.265),
                Slot(.gravitySessions, 0.661, 0.325, 0.284, 0.265),
                Slot(.limits, 0.055, 0.611, 0.284, 0.275),
                Slot(.claudeLimits, 0.358, 0.611, 0.284, 0.275),
                Slot(.gravityLimits, 0.661, 0.611, 0.284, 0.275),
            ]),
    ]
}

enum Output: String, CaseIterable, Codable {
    case main = "メインのみ"
    case all = "すべて"
    case external = "外部のみ"
    case custom = "画面を選択"
    func includes(_ screen: Display, ids: Set<String>) -> Bool {
        switch self {
        case .main: return screen.main
        case .all: return true
        case .external: return !screen.builtin
        case .custom: return ids.contains(screen.id)
        }
    }
}
struct Project: Codable, Equatable {
    var layouts = Layout.presets
    mutating func addMissingPresets() {
        let saved = Set(layouts.map(\.id))
        layouts.append(contentsOf: Layout.presets.filter { !saved.contains($0.id) })
    }
    var selected = "garden"
    var target: Output = .main
    var chosen: Set<String> = []
    var separate: [String: String] = [:]
    var wallpaper = true
    var widgets = true
    var uniformWallpaper: Bool?
    var unifiesWallpaper: Bool {
        get { uniformWallpaper == true }
        set { uniformWallpaper = newValue }
    }
    func showsWidgets(_ d: Display) -> Bool { widgets && includes(d) }
    func showsWallpaper(_ d: Display) -> Bool { wallpaper && (unifiesWallpaper || includes(d)) }
    func wallpaperLayout(on screen: Display, screens: [Display]) -> Layout {
        if unifiesWallpaper { return screens.first(where: { $0.main }).map { layout(on: $0) } ?? current }
        return layout(on: screen)
    }
    func previewLayout(on screen: Display, screens: [Display]) -> Layout {
        var result = layout(on: screen)
        let background = wallpaperLayout(on: screen, screens: screens)
        result.wallpaper = background.wallpaper
        result.effects = background.effects
        return result
    }
    mutating func usePhoto(from source: Layout, screens: [Display]) {
        let id = unifiesWallpaper ? screens.first(where: { $0.main }).map { layout(on: $0).id } ?? selected : selected
        guard let index = layouts.firstIndex(where: { $0.id == id }) else { return }
        layouts[index].wallpaper = source.wallpaper
        layouts[index].effects = source.effects
    }
    var hidePrivate = true
    var current: Layout {
        get { layouts.first(where: { $0.id == selected }) ?? layouts[0] }
        set { if let index = layouts.firstIndex(where: { $0.id == selected }) { layouts[index] = newValue } }
    }
    func layout(on screen: Display) -> Layout {
        layouts.first { $0.id == separate[screen.id] } ?? current
    }
    func includes(_ screen: Display) -> Bool { target.includes(screen, ids: chosen) }
}
enum Energy: String, Codable, CaseIterable {
    case auto = "自動"
    case saver = "省電力"
    case normal = "標準"
    func conserving(battery: Bool, lowPower: Bool) -> Bool {
        lowPower || self == .saver || (self == .auto && battery)
    }
}
enum ChannelMode: String, Codable, CaseIterable {
    case local = "Mac の通知"
    case api = "API"
    case off = "オフ"
}
struct CalendarSource: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var enabled = true
}
struct Preferences: Codable, Equatable {
    var city = "つくば"
    var latitude = 36.083
    var longitude = 140.076
    var forecast = true
    var googleCalendars: [CalendarSource]?
    var slackMode: ChannelMode?
    var discordMode: ChannelMode?
    func mode(_ kind: Kind) -> ChannelMode {
        if kind == .slack { return slackMode ?? (slack.isEmpty ? .local : .api) }
        return discordMode ?? (discord.isEmpty ? .local : .api)
    }
    mutating func setMode(_ mode: ChannelMode, for kind: Kind) {
        if kind == .slack { slackMode = mode } else { discordMode = mode }
    }
    var mail = false
    var playerAccess = false
    var useSystemMedia: Bool? = true
    var slack = ""
    var discord = ""
    var energy = Energy.auto
}
struct Library: Codable {
    var draft = Project()
    var active: Project?
    var sources = Preferences()
    var photos: [String] = []
    var originals: [String: String] = [:]
    var managed: [String: String] = [:]
    var originalScaling: [String: Int]?
    var originalClipping: [String: Bool]?
    var autoImport = true
}
