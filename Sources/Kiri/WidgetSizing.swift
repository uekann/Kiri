import Foundation

/// Fractions of the layout's content area. Widgets that share a group can reuse the same manual dimensions.
enum WidgetSize: String {
    case gauge, network, clock, weather, month, player, system, list, quota, detailedQuota

    var preferred: CGSize {
        switch self {
        case .gauge: return CGSize(width: 0.19, height: 0.078)
        case .network: return CGSize(width: 0.22, height: 0.09)
        case .clock: return CGSize(width: 0.35, height: 0.225)
        case .weather: return CGSize(width: 0.33, height: 0.16)
        case .month: return CGSize(width: 0.21, height: 0.32)
        case .player: return CGSize(width: 0.29, height: 0.155)
        case .system: return CGSize(width: 0.225, height: 0.24)
        case .list: return CGSize(width: 0.29, height: 0.27)
        case .quota: return CGSize(width: 0.25, height: 0.185)
        case .detailedQuota: return CGSize(width: 0.285, height: 0.275)
        }
    }
}

extension Kind {
    var sizing: WidgetSize {
        switch self {
        case .battery, .memory, .cpu, .disk: return .gauge
        case .network: return .network
        case .clock: return .clock
        case .month: return .month
        case .weather: return .weather
        case .playing, .music, .spotify: return .player
        case .system: return .system
        case .agenda, .mail, .slack, .discord, .sessions, .claudeSessions, .gravitySessions: return .list
        case .limits, .claudeLimits: return .quota
        case .gravityLimits: return .detailedQuota
        }
    }
}

/// Units are relative to the content area, so the same layout works on different displays.
enum WidgetGrid {
    static let unit = 0.075
    static func width(_ tier: Int) -> Double { [0.18, 0.27, 0.36][max(1, min(tier, 3)) - 1] }
    static func height(_ tier: Int) -> Double { Double(max(1, min(tier, 3))) * unit }
}

extension Kind {
    var defaultHeightTier: Int {
        switch sizing {
        case .gauge, .network: return 1
        case .weather, .player, .quota: return 2
        default: return 3
        }
    }

    func naturalHeight(width: Double) -> Double {
        switch sizing {
        case .quota: return min(0.185, max(0.153, width * 0.74))
        case .detailedQuota: return min(0.275, max(0.225, width * 1.05))
        default: return sizing.preferred.height
        }
    }
}

extension Slot {
    var placementCenter: CGPoint { anchor ?? CGPoint(x: rect.midX, y: rect.midY) }

    mutating func placeManually(_ proposed: CGRect) {
        rect = Slot.clamped(proposed)
        designFrame = nil
        anchor = nil
        rememberedSizes?[kind.sizing.rawValue] = nil
    }

    /// Only new items need a two-dimensional placement search. Replacing a widget stays in its column.
    static func vacant(_ size: CGSize, near center: CGPoint, avoiding others: [CGRect]) -> CGRect? {
        guard size.width <= 1, size.height <= 1 else { return nil }
        let first = clamped(
            CGRect(
                x: center.x - size.width / 2, y: center.y - size.height / 2,
                width: size.width, height: size.height))
        for gap in [0.008, 0.0] {
            var best: CGRect?
            var cost = Double.infinity
            let xs: [CGFloat] =
                [first.minX, 0, 1 - size.width] + others.flatMap { [$0.minX - size.width - gap, $0.maxX + gap] }
            let ys: [CGFloat] =
                [first.minY, 0, 1 - size.height] + others.flatMap { [$0.minY - size.height - gap, $0.maxY + gap] }
            for x in xs where x >= 0 && x <= 1 - size.width {
                for y in ys where y >= 0 && y <= 1 - size.height {
                    let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
                    let distance = hypot((frame.midX - center.x) * 1.55, frame.midY - center.y)
                    guard distance < cost, !others.contains(where: { frame.intersects($0) }) else { continue }
                    best = frame
                    cost = distance
                }
            }
            if let best { return best }
        }
        return nil
    }

    static func new(_ kind: Kind, among others: [Slot], reserved: [CGRect] = []) -> Slot? {
        let size = others.first { $0.kind == kind }?.rect.size ?? kind.sizing.preferred
        guard
            let r = vacant(
                size, near: CGPoint(x: 0.5, y: 0.5),
                avoiding: others.filter { $0.columnID == nil }.map(\.rect) + reserved)
        else { return nil }
        return Slot(kind, r.minX, r.minY, r.width, r.height)
    }
}

/// The list itself is never drawn on the desktop. Its members stay in the layout's ordinary slot order.
struct WidgetColumn: Codable, Equatable, Identifiable {
    var id = UUID()
    var origin = CGPoint.zero
    var widthTier = 2
    var gap = 0.25
    var capacity = 10
    var bounds: CGRect {
        CGRect(
            origin: origin,
            size: CGSize(width: WidgetGrid.width(widthTier), height: Double(capacity) * WidgetGrid.unit))
    }
}

extension Layout {
    var reservations: [CGRect] { (columns ?? []).map(\.bounds) }
    func column(_ id: UUID?) -> WidgetColumn? { columns?.first { $0.id == id } }

    private func obstacles(excluding slotID: UUID? = nil, columnID: UUID? = nil) -> [CGRect] {
        slots.filter { $0.id != slotID && $0.columnID == nil }.map(\.rect)
            + (columns ?? []).filter { $0.id != columnID }.map(\.bounds)
    }

    /// 1.2 recorded the original center when it moved a replacement. Recover the preset column where possible.
    private func design(for slot: Slot) -> CGRect {
        if let saved = slot.designFrame { return saved }
        if let point = slot.anchor, let preset = Self.presets.first(where: { $0.id == id }),
            let original = preset.slots.first(where: {
                abs($0.rect.midX - point.x) < 0.00001 && abs($0.rect.midY - point.y) < 0.00001
            })
        {
            return original.rect
        }
        return slot.rect
    }

    @discardableResult
    mutating func replace(_ id: UUID, with kind: Kind, reset: Bool = false) -> Bool {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return false }
        var slot = slots[index]
        if let columnID = slot.columnID {
            var copy = self
            copy.slots[index].kind = kind
            copy.slots[index].heightTier = nil
            guard copy.arrange(columnID) else { return false }
            self = copy
            return true
        }
        let base = design(for: slot)
        let oldKey = slot.kind.sizing.rawValue
        let key = kind.sizing.rawValue
        var sizes = slot.rememberedSizes ?? [:]
        if sizes[oldKey] == nil { sizes[oldKey] = slot.rect.size }
        let saved = sizes[key].flatMap { abs($0.width - base.width) < 0.00001 ? $0.height : nil }
        let height = reset ? kind.naturalHeight(width: base.width) : (saved ?? kind.naturalHeight(width: base.width))
        let center = base.midY
        var top = 0.0
        var bottom = 1.0
        for neighbor in obstacles(excluding: id) where neighbor.minX < base.maxX && neighbor.maxX > base.minX {
            if neighbor.maxY <= center {
                top = max(top, neighbor.maxY + min(0.004, max(0, base.minY - neighbor.maxY)))
            } else if neighbor.minY >= center {
                bottom = min(bottom, neighbor.minY - min(0.004, max(0, neighbor.minY - base.maxY)))
            } else {
                return false
            }
        }
        // Expand vertically, consuming adjacent empty space without crossing another widget.
        let available = bottom - top
        guard available + 0.000001 >= min(height, 0.075) else { return false }
        let h = min(available, height)
        let y = max(top, min(center - h / 2, bottom - h))
        let rect = CGRect(x: base.minX, y: y, width: base.width, height: h)
        guard !obstacles(excluding: id).contains(where: { rect.intersects($0) }) else { return false }
        sizes[key] = CGSize(width: base.width, height: height)
        slot.kind = kind
        slot.rect = rect
        slot.designFrame = base
        slot.anchor = CGPoint(x: base.midX, y: center)
        slot.rememberedSizes = sizes
        slots[index] = slot
        return true
    }

    /// All list edits are committed atomically, including the position of every following member.
    private mutating func arrange(_ id: UUID) -> Bool {
        guard let list = column(id), (1...13).contains(list.capacity), (0...3).contains(list.gap),
            CGRect(x: 0, y: 0, width: 1, height: 1).contains(list.bounds),
            !obstacles(columnID: id).contains(where: { list.bounds.intersects($0) })
        else { return false }
        var used = 0.0
        for i in slots.indices where slots[i].columnID == id {
            let units = slots[i].heightTier ?? slots[i].kind.defaultHeightTier
            guard (1...3).contains(units), used + Double(units) <= Double(list.capacity) + 0.000001 else {
                return false
            }
            slots[i].rect = CGRect(
                x: list.origin.x, y: list.origin.y + used * WidgetGrid.unit,
                width: list.bounds.width, height: WidgetGrid.height(units))
            used += Double(units) + list.gap
        }
        return true
    }

    mutating func createColumn(startingWith kind: Kind, width: Int = 2) -> UUID? {
        var list = WidgetColumn(widthTier: width)
        for capacity in stride(from: 10, through: kind.defaultHeightTier, by: -1) {
            list.capacity = capacity
            guard let rect = Slot.vacant(list.bounds.size, near: CGPoint(x: 0.5, y: 0.5), avoiding: obstacles())
            else { continue }
            list.origin = rect.origin
            var copy = self
            copy.columns = (columns ?? []) + [list]
            guard let first = copy.append(kind, to: list.id) else { return nil }
            self = copy
            return first
        }
        return nil
    }

    mutating func append(_ kind: Kind, to column: UUID) -> UUID? {
        var slot = Slot(kind, 0, 0, 0, 0)
        slot.columnID = column
        var copy = self
        copy.slots.append(slot)
        guard copy.arrange(column) else { return nil }
        self = copy
        return slot.id
    }

    mutating func configure(_ list: WidgetColumn) -> Bool {
        guard let i = columns?.firstIndex(where: { $0.id == list.id }) else { return false }
        var copy = self
        var updated = list
        updated.origin.x = max(0, min(1 - list.bounds.width, list.origin.x))
        updated.origin.y = max(0, min(1 - list.bounds.height, list.origin.y))
        copy.columns?[i] = updated
        guard copy.arrange(list.id) else { return false }
        self = copy
        return true
    }

    mutating func resize(_ id: UUID, width: Int?, height: Int) -> Bool {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return false }
        if let list = slots[index].columnID {
            var copy = self
            copy.slots[index].heightTier = height
            guard copy.arrange(list) else { return false }
            self = copy
        } else {
            let old = slots[index].rect
            let w = width.map(WidgetGrid.width) ?? old.width
            let h = WidgetGrid.height(height)
            let r = Slot.clamped(CGRect(x: old.midX - w / 2, y: old.midY - h / 2, width: w, height: h))
            guard !obstacles(excluding: id).contains(where: { r.intersects($0) }) else { return false }
            slots[index].placeManually(r)
        }
        return true
    }

    mutating func removeSlot(_ id: UUID) {
        guard let slot = slots.first(where: { $0.id == id }) else { return }
        slots.removeAll { $0.id == id }
        if let list = slot.columnID {
            if !slots.contains(where: { $0.columnID == list }) {
                columns?.removeAll { $0.id == list }
            } else {
                _ = arrange(list)
            }
        }
    }

    mutating func ungroup(_ id: UUID) {
        columns?.removeAll { $0.id == id }
        for index in slots.indices where slots[index].columnID == id {
            slots[index].columnID = nil
            slots[index].heightTier = nil
        }
    }
}
