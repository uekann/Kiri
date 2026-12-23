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

extension Slot {
    var placementCenter: CGPoint { anchor ?? CGPoint(x: rect.midX, y: rect.midY) }

    /// A template can use a different size for each kind, even within a single size group.
    static func matchingSize(for kind: Kind, near center: CGPoint, among others: [Slot]) -> CGSize? {
        func distance(_ rect: CGRect) -> Double {
            hypot((rect.midX - center.x) * 1.55, rect.midY - center.y)
        }
        return others.filter { $0.kind == kind }.min { distance($0.rect) < distance($1.rect) }?.rect.size
    }

    mutating func placeManually(_ proposed: CGRect) {
        rect = Slot.clamped(proposed)
        anchor = nil
        rememberedSizes?[kind.sizing.rawValue] = nil
    }

    /// Test the original center and the nearest edges of adjacent widgets before reducing the size.
    static func fitted(
        size: CGSize, at center: CGPoint, avoiding occupied: [CGRect], allowShrink: Bool = true
    ) -> CGRect? {
        var best: CGRect?
        var bestCost = Double.infinity
        // Prefer a little space between frames. For an exact match, give up the gap before giving up the fit.
        let attempts = allowShrink
            ? [1.0, 0.94, 0.88, 0.82, 0.76, 0.7].map { ($0, 0.008) }
            : [(1.0, 0.008), (1.0, 0.0)]
        for (scale, gap) in attempts {
            if gap == 0 && best != nil { break }
            let penalty = (1 - scale) * 0.62
            if penalty >= bestCost { break }
            let width = max(0.08, min(1, size.width * scale))
            let height = max(0.045, min(1, size.height * scale))
            let origin = CGPoint(x: center.x - width / 2, y: center.y - height / 2)
            let first = clamped(CGRect(x: origin.x, y: origin.y, width: width, height: height))
            if scale == 1 && !occupied.contains(where: { first.intersects($0) }) { return first }
            let xs: [CGFloat] =
                [first.minX, 0, 1 - width] + occupied.flatMap { [$0.minX - width - gap, $0.maxX + gap] }
            let ys: [CGFloat] =
                [first.minY, 0, 1 - height] + occupied.flatMap { [$0.minY - height - gap, $0.maxY + gap] }
            for x in xs where x >= 0 && x <= 1 - width {
                for y in ys where y >= 0 && y <= 1 - height {
                    let rect = CGRect(x: x, y: y, width: width, height: height)
                    let cost = hypot((rect.midX - center.x) * 1.55, rect.midY - center.y) + penalty
                    if cost < bestCost, !occupied.contains(where: { rect.intersects($0) }) {
                        bestCost = cost
                        best = rect
                    }
                }
            }
        }
        return best
    }
}

extension Layout {
    @discardableResult
    mutating func replace(_ id: UUID, with kind: Kind, reset: Bool = false) -> Bool {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return false }
        var slot = slots[index]
        let center = slot.placementCenter
        let others = slots.filter { $0.id != id }
        let matching = reset ? nil : Slot.matchingSize(for: kind, near: center, among: others)
        let key = kind.sizing.rawValue
        let sameGroup = slot.kind.sizing == kind.sizing
        let remembered = slot.rememberedSizes?[key]
        if !reset, matching == nil, sameGroup,
            slot.kind == kind || remembered == nil || remembered == slot.rect.size
        {
            slots[index].kind = kind
            return true
        }
        let target = reset ? kind.sizing.preferred : (matching ?? remembered ?? kind.sizing.preferred)
        guard let rect = Slot.fitted(
            size: target, at: center, avoiding: others.map(\.rect), allowShrink: matching == nil)
        else { return false }
        var sizes = slot.rememberedSizes ?? [:]
        if sizes[slot.kind.sizing.rawValue] == nil { sizes[slot.kind.sizing.rawValue] = slot.rect.size }
        // A same-group match borrows its neighbor's size. Keep the old size for switching back.
        if matching == nil || !sameGroup || slot.kind == kind { sizes[key] = target }
        slot.kind = kind
        slot.rect = rect
        slot.anchor = center
        slot.rememberedSizes = sizes
        slots[index] = slot
        return true
    }
}
