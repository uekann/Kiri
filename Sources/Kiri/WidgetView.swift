import AppKit
import Combine

extension NSColor {
    convenience init(rgb: Int) {
        self.init(
            srgbRed: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255, alpha: 1)
    }
}
extension Date {
    private static var formats: [String: DateFormatter] = [:]
    func label(_ format: String, jp: Bool = false) -> String {
        let key = format + (jp ? "jp" : "us")
        if let f = Self.formats[key] { return f.string(from: self) }
        let f = DateFormatter()
        f.locale = Locale(identifier: jp ? "ja_JP" : "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = format
        Self.formats[key] = f
        return f.string(from: self)
    }
}
/// All drawing uses flipped AppKit points, both in the preview and on the desktop.
final class WidgetView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    var hub: LiveData!
    var kind: Kind = .clock
    var theme = Theme()
    var hiddenContent = false
    var controls = false
    private var subscription: AnyCancellable?

    func bind(_ data: LiveData, _ newKind: Kind, _ style: Theme, redact: Bool = false, interactive: Bool = false) {
        if hub !== data || kind != newKind || theme != style || redact != hiddenContent || interactive != controls {
            hub = data
            kind = newKind
            theme = style
            hiddenContent = redact
            controls = interactive
            subscription = data.changed.sink { [weak self] kinds in
                guard let self, kinds.contains(self.kind) else { return }
                self.needsDisplay = true
            }
            needsDisplay = true
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        guard let hub, bounds.width >= 1, bounds.height >= 1 else { return }
        Painter(bounds.width, bounds.height, theme, hub.snapshot).paint(
            kind, redact: hiddenContent, controls: controls)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard controls else { return }
        let source =
            kind == .playing && hub.snapshot.tracks[.playing] != nil
            ? Kind.playing : hub.snapshot.track(kind)?.source ?? kind
        if source == .playing && hub.snapshot.track(kind) == nil { return }
        let loc = convert(event.locationInWindow, from: nil)
        let x = loc.x / bounds.width
        if bounds.width / bounds.height > 2.05 {
            Automation.control(.toggle, for: source)
        } else if loc.y / bounds.height > 0.69 {
            Automation.control(x < 0.39 ? .previous : x > 0.61 ? .next : .toggle, for: source)
        }
    }
}
struct Painter {
    let w: Double, h: Double, theme: Theme, s: Snapshot
    var fg: NSColor { NSColor(rgb: theme.foreground) }
    var accent: NSColor { NSColor(rgb: theme.accent) }
    var muted: NSColor { fg.withAlphaComponent(0.74) }
    var unit: Double { min(w, h) }
    var jp: Bool { theme.japanese }
    init(_ width: Double, _ height: Double, _ theme: Theme, _ snapshot: Snapshot) {
        w = width
        h = height
        self.theme = theme
        s = snapshot
    }
    func fill(_ r: CGRect, _ color: NSColor, radius: Double = 0) {
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    }
    func text(
        _ value: String, _ x: Double, _ y: Double, _ width: Double, _ size: Double,
        _ weight: NSFont.Weight = .semibold,
        _ color: NSColor? = nil, align: NSTextAlignment = .center, fit: Bool = true
    ) {
        guard width > 0, !value.isEmpty else { return }
        var font = NSFont.systemFont(ofSize: max(1, size), weight: weight)
        let word = value as NSString
        if fit {
            let measured = word.size(withAttributes: [.font: font]).width
            if measured > width {
                font = NSFont.systemFont(ofSize: max(1, font.pointSize * width / measured), weight: weight)
            }
        }
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        style.maximumLineHeight = font.ascender - font.descender + font.leading
        let height = style.maximumLineHeight
        let rect = CGRect(x: x, y: y - height / 2, width: width + 0.15, height: height + 2)
        word.draw(in: rect, withAttributes: [.font: font, .paragraphStyle: style, .foregroundColor: color ?? fg])
    }
    func icon(_ name: String, _ x: Double, _ y: Double, _ size: Double, _ color: NSColor? = nil) {
        let config = NSImage.SymbolConfiguration(pointSize: max(6, size), weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color ?? fg]))
        guard
            let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
                config)
        else { return }
        let k = size / max(1, max(image.size.width, image.size.height))
        let width = k * image.size.width
        let height = k * image.size.height
        image.draw(
            in: CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height), from: .zero,
            operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    func bar(_ rect: CGRect, _ level: Double, _ tint: NSColor) {
        fill(rect, fg.withAlphaComponent(0.20), radius: rect.height / 2)
        if level > 0 {
            fill(
                CGRect(x: rect.minX, y: rect.minY, width: rect.width * level, height: rect.height), tint,
                radius: rect.height / 2)
        }
    }
    func paint(_ kind: Kind, redact: Bool = false, controls: Bool = false) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let legacyPlayer = theme.borderOpacity == nil && theme.panels == 0
            && [.playing, .music, .spotify].contains(kind)
        let radius = theme.hasRoundCorners ? (legacyPlayer ? unit * 0.07 : min(w * 0.067, h * 0.17)) : 0
        if theme.panels > 0 && (kind != .clock || theme.panelRGB != nil) {
            fill(CGRect(x: 0, y: 0, width: w, height: h),
                 NSColor(rgb: theme.background).withAlphaComponent(theme.panels), radius: radius)
        }
        let opacity = theme.borderOpacity ?? (legacyPlayer ? 0.52 : 0)
        if opacity > 0 {
            let thickness = max(0.5, w * 0.0035 * (theme.borderWidth ?? 1))
            let bounds = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: thickness / 2, dy: thickness / 2)
            let r = max(0, radius - thickness / 2)
            let outline = NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r)
            NSColor(rgb: theme.outline).withAlphaComponent(opacity).setStroke()
            outline.lineWidth = thickness
            outline.stroke()
        }
        if !theme.darkText {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.42)
            shadow.shadowOffset = NSSize(width: 0, height: -min(1.5, unit * 0.009))
            shadow.shadowBlurRadius = min(7, max(1, unit * 0.04))
            shadow.set()
        }
        if redact {
            empty(kind, "外部画面では非表示です", symbol: "lock.fill")
            return
        }
        switch kind {
        case .clock: clock()
        case .month: month()
        case .weather: weather()
        case .music, .playing, .spotify: player(kind, controls: controls)
        case .cpu, .memory, .disk: gauge(kind, top: 0, height: h)
        case .system:
            for (i, item) in [Kind.cpu, .memory, .disk].enumerated() {
                gauge(item, top: h * Double(i) / 3, height: h / 3)
            }
        case .battery: battery()
        case .network: network()
        case .limits: limits()
        case .claudeLimits, .gravityLimits: allowance(kind)
        case .sessions, .claudeSessions, .gravitySessions, .mail, .slack, .discord, .agenda: list(kind)
        }
    }
    func empty(_ kind: Kind, _ message: String, symbol: String? = nil) {
        let size = min(w * 0.11, h * 0.26)
        icon(symbol ?? kind.symbol, w / 2, h * 0.30, size)
        text(kind.title, 0.05 * w, h * 0.56, 0.9 * w, size * 0.64, .bold)
        text(message, 0.05 * w, h * 0.78, 0.9 * w, size * 0.51, .medium, muted)
    }
    func clock() {
        let date = s.now.label(jp ? "M月d日  EEEE" : "EEEE  d MMM", jp: jp).uppercased()
        text(date, 0.045 * w, h * 0.15, 0.91 * w, h * 0.197, theme.thinClock ? .medium : .heavy)
        text(s.now.label("HH:mm"), 0.012 * w, h * 0.606, w * 0.976, h * 0.712, theme.thinClock ? .light : .heavy)
    }
    func month() {
        let calendar = Calendar(identifier: .gregorian)
        guard let start = calendar.dateInterval(of: .month, for: s.now)?.start,
            let length = calendar.range(of: .day, in: .month, for: s.now)?.count
        else { return }
        let first = calendar.component(.weekday, from: start) - 1
        let rows = ceil(Double(first + length) / 7)
        let x = w * 0.91 / 7
        let y = h * 0.742 / (rows + 1)
        let size = min(x, y)
        text(
            s.now.label(jp ? "yyyy年 M月" : "MMMM   yyyy", jp: jp).uppercased(), w * 0.05, h * 0.104, w * 0.90,
            min(w * 0.078, h * 0.089), .bold)
        for col in 0..<7 {
            let day =
                (jp ? ["日", "月", "火", "水", "木", "金", "土"] : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])[col]
            text(day, 0.045 * w + x * Double(col), h * 0.195 + y / 2, x, size * 0.419, .medium, muted)
        }
        let today = calendar.component(.day, from: s.now)
        for d in 1...length {
            let slot = first + d - 1
            let left = 0.045 * w + Double(slot % 7) * x
            let top = h * 0.195 + y * (1.5 + Double(slot / 7))
            if d == today {
                fill(
                    CGRect(
                        x: left + x / 2 - size * 0.438, y: top - size * 0.438, width: size * 0.876,
                        height: size * 0.876), fg, radius: size)
            }
            let tint: NSColor = today == d ? (theme.darkText ? .white : .black) : fg
            text(String(d), left, top, x, size * 0.439, d == today ? .bold : .medium, tint)
        }
    }
    func weather() {
        guard let forecast = s.weather else {
            empty(.weather, s.messages[.weather] ?? (s.city + " · Open-Meteo"))
            return
        }
        let count = forecast.days.count
        let column = w * 0.92 / Double(count)
        let size = min(column * 0.31, h * 0.133)
        text(forecast.city, 0.05 * w, h * 0.13, w * 0.59, size, .bold, fg, align: .left)
        if s.messages[.weather] != nil {
            text("前回の予報", w * 0.6, h * 0.13, w * 0.35, size * 0.72, .medium, muted, align: .right)
        }
        for (i, day) in forecast.days.enumerated() {
            let x = w * 0.04 + Double(i) * column
            if i == 0 {
                fill(
                    CGRect(x: x, y: h * 0.245, width: column * 0.96, height: h * 0.70), fg.withAlphaComponent(0.15),
                    radius: size * 0.52)
            }
            text(day.date.label(jp ? "E" : "EEE", jp: jp), x, h * 0.37, column, size * 0.86, .bold)
            icon(day.symbol, x + column / 2, h * 0.586, size * 1.61, day.code <= 1 ? NSColor(rgb: 0xFFC236) : fg)
            text("\(day.temperature)°", x, h * 0.806, column, size * 1.13, .bold)
        }
    }
    func player(_ kind: Kind, controls: Bool) {
        let track = s.track(kind)
        let source = track?.source ?? kind
        let title = track?.title ?? "再生待ち"
        let subtitle =
            track?.artist ?? s.messages[kind] ?? (kind == .playing ? "Spotify  /  Apple Music" : kind.title)
        let tint = source == .spotify ? NSColor(rgb: 0x5BDF92) : accent
        let isWide = w / h > 2.05
        let center = isWide ? CGPoint(x: h * 0.52, y: h * 0.50) : CGPoint(x: w * 0.50, y: h * 0.333)
        let size = isWide ? h * 0.63 : min(h * 0.30, w * 0.39)
        let record = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        fill(record, NSColor(rgb: 0x252629), radius: size / 2)
        for ring in [0.047, 0.097, 0.147, 0.197] {
            let groove = NSBezierPath(ovalIn: record.insetBy(dx: size * ring, dy: size * ring))
            groove.lineWidth = size * 0.014
            NSColor.white.withAlphaComponent(0.13).setStroke()
            groove.stroke()
        }
        fill(record.insetBy(dx: size * 0.28, dy: size * 0.28), tint, radius: size)
        icon("music.note", center.x, center.y, size * 0.255, .black)
        if isWide {
            let x = h * 0.974
            let available = w - x - h * 0.47
            let measured = (title as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .bold)
            ]).width
            let fontSize = min(h * 0.176, max(h * 0.114, 19 * available / max(1, measured)))
            text(title, x, h * 0.395, available, fontSize, .bold, fg, align: .left, fit: false)
            text(
                subtitle, x, h * 0.652, available, min(h * 0.133, fontSize * 0.85), .medium, muted, align: .left,
                fit: false)
            icon(track?.playing == true ? "pause.fill" : "play.fill", w - h * 0.26, h * 0.50, h * 0.18)
        } else {
            let base = min(w * 0.076, h * 0.075)
            text(
                source == .playing ? track?.player ?? "NOW PLAYING" : source.title, 0.075 * w, 0.102 * h, 0.75 * w,
                base * 0.70, .bold, fg, align: .left)
            icon("waveform", 0.887 * w, 0.102 * h, base * 1.1, tint)
            text(title, 0.056 * w, 0.579 * h, 0.888 * w, base, .bold, fg, fit: false)
            text(subtitle, 0.056 * w, 0.683 * h, 0.888 * w, base * 0.74, .medium, muted, fit: false)
            if controls || track != nil {
                icon("backward.end.fill", 0.27 * w, h * 0.852, base)
                icon(track?.playing == true ? "pause.fill" : "play.fill", 0.5 * w, h * 0.852, base * 1.2)
                icon("forward.end.fill", 0.73 * w, h * 0.852, base)
            } else {
                for i in -7...7 {
                    let level = (0.015 + 0.037 * abs(sin(Double(i) * 1.3))) * h
                    fill(
                        CGRect(
                            x: w * 0.495 + Double(i) * w * 0.018, y: h * 0.852 - level / 2, width: w * 0.009,
                            height: level), muted, radius: w * 0.005)
                }
            }
        }
    }
    func gauge(_ kind: Kind, top: Double, height: Double) {
        let reading = s.gauges[kind]
        let value = reading?.fraction ?? 0
        let tint = value > 0.90 ? NSColor(rgb: 0xFF7964) : accent
        let size = min(w * 0.068, height * 0.38)
        let right = (kind == .memory ? "RAM" : (kind == .disk ? "SSD" : "CPU"))
        let y = top + height * 0.5
        text(right, w * 0.803, y, w * 0.15, size * 0.89, .bold, fg, align: .right)
        text(reading?.percent ?? "—", w * 0.565, y, w * 0.202, size, .heavy, fg, align: .right)
        if kind == .cpu {
            let step = w * 0.49 / 19
            for i in 0..<19 {
                fill(
                    CGRect(
                        x: w * 0.05 + step * Double(i), y: y - size * 0.445, width: step * 0.58, height: size * 0.89),
                    Double(i) + 0.5 <= value * 19 ? tint : fg.withAlphaComponent(0.24), radius: step * 0.29)
            }
        } else {
            text(reading?.detail ?? "—", w * 0.05, y - size * 0.28, w * 0.49, size * 0.61, .bold, fg, align: .left)
            bar(CGRect(x: w * 0.05, y: y + size * 0.265, width: w * 0.49, height: size * 0.218), value, tint)
        }
    }
    func battery() {
        let base = min(w * 0.083, h * 0.39)
        let label = s.power.level?.detail ?? "電源接続中"
        text(label, w * 0.05, h * 0.5, w * 0.495, base * 0.614, .medium, muted, align: .left)
        text(s.power.level?.percent ?? "AC", w * 0.51, h * 0.5, w * 0.24, base * 0.89, .bold, fg, align: .right)
        let value = Int(((s.power.level?.fraction ?? 1) * 4).rounded()) * 25
        icon(
            s.power.charging ? "battery.100percent.bolt" : "battery.\(value)percent", 0.877 * w, h / 2, base * 1.89,
            value < 25 ? .systemRed : fg)
    }
    func network() {
        let size = min(w * 0.057, h * 0.289)
        for i in 0...1 {
            let x = w * (i == 0 ? 0.05 : 0.535)
            let value = s.speed.map { Throughput.format(i == 0 ? $0.down : $0.up) } ?? "—"
            icon(
                i == 0 ? "arrow.down" : "arrow.up", x + size * 0.44, h * 0.4, size,
                i == 0 ? accent : NSColor(rgb: 0x6EB6FF))
            text(value, x + size, h * 0.40, w * 0.363, size, .bold, fg, align: .left)
            text(
                i == 0 ? "RECEIVED" : "SENT", x + size, h * 0.704, w * 0.363, size * 0.662, .semibold, muted,
                align: .left)
        }
    }
    func heading(_ kind: Kind, _ label: String) {
        let base = min(h * 0.119, w * 0.067)
        icon(kind.symbol, w * 0.067, h * 0.157, base * 1.08, accent)
        text(label, w * 0.135, h * 0.157, w * 0.81, base, .bold, fg, align: .left)
    }
    func limits() {
        let items = s.codex.quotas
        guard !items.isEmpty else {
            empty(.limits, "利用記録を待っています")
            return
        }
        heading(.limits, "Codex  ·  残量")
        let row = h * 0.689 / Double(items.count)
        let base = min(w * 0.057, row * 0.378)
        for (index, item) in items.enumerated() {
            let y = h * 0.28 + row * Double(index) + row * 0.28
            let valid = item.reset > s.now
            let date = item.reset.label(
                Calendar.current.isDate(item.reset, inSameDayAs: s.now) ? "HH:mm" : "M/d HH:mm")
            text(item.label, w * 0.05, y, w * 0.223, base, .semibold, fg, align: .left)
            text(valid ? date + " 更新" : "更新待ち", w * 0.265, y, w * 0.448, base * 0.747, .medium, muted)
            text(valid ? item.remaining.percent : "—", 0.72 * w, y, w * 0.226, base * 1.15, .bold, fg, align: .right)
            bar(
                CGRect(x: 0.05 * w, y: y + row * 0.284, width: w * 0.896, height: min(base * 0.282, row * 0.105)),
                valid ? item.remaining.fraction : 0, accent)
        }
        if items.count == 1, let stamp = s.codex.observed {
            text(
                stamp.label("M/d HH:mm") + " 時点の記録", 0.05 * w, 0.859 * h, w * 0.90, base * 0.72, .medium, muted,
                align: .left)
        }
    }
    func allowance(_ kind: Kind) {
        guard let items = s.allowances[kind]?.prefix(4), !items.isEmpty else {
            empty(kind, s.messages[kind] ?? (kind == .claudeLimits ? "「連携」で残量表示を設定" : "利用枠を確認中です"))
            return
        }
        let label = kind == .claudeLimits ? "Claude  ·  残量" : "Antigravity  ·  残量"
        heading(kind, label)
        if kind == .claudeLimits, let stamp = items.first?.observed, s.now.timeIntervalSince(stamp) > 3600 {
            text(
                stamp.label("M/d HH:mm") + " 時点", 0.63 * w, h * 0.157, 0.32 * w, min(w * 0.037, h * 0.08), .medium,
                muted, align: .right)
        }
        let row = h * 0.69 / Double(items.count)
        let base = min(w * 0.052, row * 0.46)
        for (index, item) in items.enumerated() {
            let y = h * 0.28 + row * (Double(index) + 0.33)
            let valid = item.reset.map { $0 > s.now } ?? true
            let date = item.reset ?? item.observed
            let format = Calendar.current.isDate(date, inSameDayAs: s.now) ? "HH:mm" : "M/d HH:mm"
            let stamp = valid ? date.label(format) + (item.reset == nil ? " 時点" : " 更新") : "更新待ち"
            text(item.name, 0.05 * w, y, 0.4 * w, base, .semibold, fg, align: .left)
            text(stamp, 0.46 * w, y, 0.30 * w, base * 0.8, .medium, muted)
            text(item.remaining(at: s.now), 0.77 * w, y, 0.18 * w, base * 1.15, .bold, fg, align: .right)
            if let fraction = item.fraction {
                bar(
                    CGRect(x: 0.05 * w, y: y + row * 0.33, width: 0.9 * w, height: min(base * 0.24, row * 0.085)),
                    valid ? min(1, max(0, fraction)) : 0, accent)
            }
        }
    }
    func list(_ kind: Kind) {
        var entries = kind == .sessions ? s.codex.items : s.entries[kind] ?? []
        if kind == .agenda {
            let horizon = Calendar.current.date(byAdding: .day, value: 14, to: s.now) ?? .distantFuture
            entries = entries.filter { ($0.endDate ?? .distantFuture) > s.now && ($0.date ?? .distantPast) < horizon }
        }
        if entries.isEmpty {
            if kind == .slack || kind == .discord {
                empty(kind, s.chatPlaceholder(kind))
                return
            }
            let fallback =
                [.sessions, .claudeSessions, .gravitySessions].contains(kind)
                ? "セッションがありません"
                : (s.entries[kind] == nil ? "「連携」で設定できます" : (kind == .agenda ? "2週間以内の予定はありません" : "新着はありません"))
            empty(kind, s.messages[kind] ?? fallback)
            return
        }
        let suffix =
            s.badges[kind].map { "  ·  " + $0 } ?? (kind == .agenda && s.messages[kind] != nil ? "  ·  一部未更新" : "")
        heading(kind, kind.title + suffix)
        let maxCount = min(5, max(1, Int(h * 6.3 / w)))
        let count = min(maxCount, entries.count)
        let row = h * 0.68 / Double(max(count, min(maxCount, 3)))
        let size = min(w * 0.054, row * 0.44)
        for (i, item) in entries.prefix(count).enumerated() {
            let y = h * 0.273 + (Double(i) + 0.47) * row
            var time = item.date?.label("HH:mm") ?? ""
            let today = item.date.map { Calendar.current.isDate($0, inSameDayAs: s.now) } ?? true
            if !today { time = item.date?.label(kind == .agenda ? "M/d HH:mm" : "M/d") ?? "" }
            if kind == .agenda && item.detail == "終日" {
                time = today ? item.detail : (item.date?.label("M/d") ?? "") + " 終日"
            }
            let lines = !item.detail.isEmpty && row > size * 2.6 && kind != .agenda
            let start = kind == .agenda ? 0.305 : 0.235
            text(time, w * 0.05, y, w * (start - 0.075), size * 0.83, .semibold, accent, align: .left)
            text(
                item.title, w * start, y - (lines ? size * 0.5 : 0), w * (0.95 - start), size, .medium, fg,
                align: .left, fit: false)
            if lines {
                text(
                    item.detail, w * start, y + size * 0.6, w * (0.95 - start), size * 0.72, .regular, muted,
                    align: .left, fit: false)
            }
            if i > 0 {
                fill(CGRect(x: w * 0.05, y: y - row / 2, width: w * 0.9, height: 0.5), fg.withAlphaComponent(0.18))
            }
        }
    }
}
