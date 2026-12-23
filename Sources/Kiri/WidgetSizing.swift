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
                avoiding: others.map(\.rect) + reserved)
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
    // A designer can choose an exact width between the three grid sizes.
    var templateWidth: Double?
    // An authored column keeps its original spacing until the first edit that packs its rows.
    var packed: Bool?
    var width: Double { widthTier == 0 ? (templateWidth ?? WidgetGrid.width(2)) : WidgetGrid.width(widthTier) }
    var isTemplate: Bool { templateWidth != nil }
    var bounds: CGRect {
        CGRect(
            origin: origin,
            size: CGSize(width: width, height: Double(capacity) * WidgetGrid.unit))
    }
}

extension Layout {
    var reservations: [CGRect] { (columns ?? []).map(\.bounds) }
    func column(_ id: UUID?) -> WidgetColumn? { columns?.first { $0.id == id } }

    /// Use an existing column only if its reserved space leaves no room for a free widget.
    mutating func addWidget(_ kind: Kind) -> UUID? {
        if let item = Slot.new(kind, among: slots, reserved: reservations) {
            slots.append(item)
            return item.id
        }
        let width = kind.sizing.preferred.width
        let candidates = (columns ?? []).sorted { abs($0.width - width) < abs($1.width - width) }
        for list in candidates {
            if let item = append(kind, to: list.id) { return item }
        }
        return nil
    }

    func obstacles(excluding slotID: UUID? = nil, columnID: UUID? = nil) -> [CGRect] {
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
        let list = column(slot.columnID)
        if let columnID = slot.columnID, list?.isTemplate != true || list?.packed == true {
            var copy = self
            if slot.kind != kind { copy.slots[index].freeSize = nil }
            copy.slots[index].kind = kind
            copy.slots[index].heightTier = nil
            copy.slots[index].rect.size.height = 0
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
        var top = list?.bounds.minY ?? 0
        var bottom = list?.bounds.maxY ?? 1
        let neighbors =
            obstacles(excluding: id, columnID: list?.id)
            + slots.compactMap { other in
                other.id != id && other.columnID != nil && other.columnID == list?.id ? other.rect : nil
            }
        for neighbor in neighbors where neighbor.minX < base.maxX && neighbor.maxX > base.minX {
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
        guard available + 0.000001 >= min(height, list == nil ? 0.075 : min(0.075, base.height)) else { return false }
        let h = min(available, height)
        let y = max(top, min(center - h / 2, bottom - h))
        let rect = CGRect(x: base.minX, y: y, width: base.width, height: h)
        guard !neighbors.contains(where: { rect.intersects($0) }) else { return false }
        sizes[key] = CGSize(width: base.width, height: height)
        slot.kind = kind
        slot.heightTier = nil
        slot.rect = rect
        slot.designFrame = base
        slot.anchor = CGPoint(x: base.midX, y: center)
        slot.rememberedSizes = sizes
        slots[index] = slot
        return true
    }

    private func fits(_ list: WidgetColumn) -> Bool {
        (1...13).contains(list.capacity) && (0...3).contains(list.gap) && (0...3).contains(list.widthTier)
            && (0.08...1).contains(list.width) && CGRect(x: 0, y: 0, width: 1, height: 1).contains(list.bounds)
            && !obstacles(columnID: list.id).contains(where: { list.bounds.intersects($0) })
    }

    /// Structural edits pack a list once, on a copy. Existing template members retain their authored heights.
    mutating func arrange(_ id: UUID) -> Bool {
        guard let list = column(id), fits(list) else { return false }
        if list.isTemplate, let i = columns?.firstIndex(where: { $0.id == id }) { columns?[i].packed = true }
        var y = list.origin.y
        for i in slots.indices where slots[i].columnID == id {
            let slot = slots[i]
            let tier = slot.heightTier ?? slot.kind.defaultHeightTier
            guard (1...3).contains(tier) else { return false }
            let height =
                list.isTemplate && slot.heightTier == nil && slot.rect.height > 0
                ? slot.rect.height : WidgetGrid.height(tier)
            guard y + height <= list.bounds.maxY + 1e-9 else { return false }
            slots[i].rect = CGRect(x: list.origin.x, y: y, width: list.width, height: height)
            slots[i].anchor = nil
            slots[i].designFrame = nil
            y += height + list.gap * WidgetGrid.unit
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
        guard let original = column(list.id), fits(updated) else { return false }
        copy.columns?[i] = updated
        if original.gap != updated.gap {
            guard copy.arrange(list.id) else { return false }
        } else {
            // Moving the list by its handle or changing its limit must not reset the template's spacing.
            for index in copy.slots.indices where copy.slots[index].columnID == list.id {
                var slot = copy.slots[index]
                let dx = updated.origin.x - original.origin.x
                let dy = updated.origin.y - original.origin.y
                slot.rect = slot.rect.offsetBy(dx: dx, dy: dy)
                if original.width != updated.width {
                    slot.rect.origin.x = updated.origin.x
                    slot.rect.size.width = updated.width
                    slot.anchor = nil
                    slot.designFrame = nil
                } else {
                    slot.designFrame = slot.designFrame?.offsetBy(dx: dx, dy: dy)
                    if let anchor = slot.anchor { slot.anchor = CGPoint(x: anchor.x + dx, y: anchor.y + dy) }
                }
                guard slot.rect.maxY <= updated.bounds.maxY + 1e-9 else { return false }
                copy.slots[index] = slot
            }
        }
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
        if let list = slot.columnID { _ = compactAfterRemoval(list) }
    }

    mutating func ungroup(_ id: UUID) {
        columns?.removeAll { $0.id == id }
        for index in slots.indices where slots[index].columnID == id {
            slots[index].columnID = nil
            slots[index].heightTier = nil
            slots[index].freeSize = nil
        }
    }
}
