import Foundation

extension Layout {
    func members(of column: UUID, excluding moving: UUID? = nil) -> [Slot] {
        slots.filter { $0.columnID == column && $0.id != moving }
    }

    func dropTarget(at location: CGPoint) -> WidgetColumn? {
        columns?.first { $0.bounds.contains(location) }
    }

    /// Indices are relative to the destination after the moving item has been removed.
    func dropIndex(in list: WidgetColumn, excluding id: UUID, at y: Double) -> Int {
        members(of: list.id, excluding: id).prefix { $0.rect.midY < y }.count
    }

    /// Update both lists atomically so a full destination cannot remove a source item.
    @discardableResult
    mutating func insert(_ id: UUID, into destination: UUID, at index: Int) -> Bool {
        guard column(destination) != nil, let i = slots.firstIndex(where: { $0.id == id }) else { return false }
        var copy = self
        var item = copy.slots.remove(at: i)
        let source = item.columnID
        let positions = copy.slots.indices.filter { copy.slots[$0].columnID == destination }
        guard (0...positions.count).contains(index) else { return false }
        if source == destination && slots[..<i].filter({ $0.columnID == source }).count == index { return true }
        if let source, source != destination, !copy.compactAfterRemoval(source) { return false }
        if source != destination {
            if source == nil { item.freeSize = item.rect.size }
            item.rect.size.height = WidgetGrid.height(item.heightTier ?? item.kind.defaultHeightTier)
            item.rememberedSizes = nil
        }
        item.columnID = destination
        let global =
            index < positions.count ? positions[index] : positions.last.map { $0 + 1 } ?? min(i, copy.slots.count)
        copy.slots.insert(item, at: global)
        guard copy.arrange(destination) else { return false }
        self = copy
        return true
    }

    mutating func compactAfterRemoval(_ id: UUID) -> Bool {
        if !slots.contains(where: { $0.columnID == id }) {
            columns?.removeAll { $0.id == id }
            return true
        }
        return arrange(id)
    }

    @discardableResult
    mutating func drop(_ id: UUID, at location: CGPoint, frame: CGRect) -> Bool {
        if let list = dropTarget(at: location) {
            return insert(id, into: list.id, at: dropIndex(in: list, excluding: id, at: location.y))
        }
        guard let i = slots.firstIndex(where: { $0.id == id }) else { return false }
        let item = slots[i]
        var candidates = [frame]
        if let size = item.freeSize {
            candidates.insert(
                CGRect(
                    x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                    width: size.width, height: size.height), at: 0)
        }
        for candidate in candidates {
            var copy = self
            copy.slots[i].columnID = nil
            copy.slots[i].heightTier = nil
            copy.slots[i].freeSize = nil
            copy.slots[i].placeManually(candidate)
            if let source = item.columnID, !copy.compactAfterRemoval(source) { continue }
            guard !copy.obstacles(excluding: id).contains(where: { $0.intersects(copy.slots[i].rect) })
            else { continue }
            self = copy
            return true
        }
        return false
    }

    // Templates can store slots row by row. In the inspector, keep members of a column together.
    var inspectorSlots: [Slot] {
        var seen = Set<UUID>()
        var result = [Slot]()
        for slot in slots {
            if let list = slot.columnID {
                if seen.insert(list).inserted { result += members(of: list) }
            } else {
                result.append(slot)
            }
        }
        return result
    }

    func columnNumber(_ id: UUID) -> Int {
        (columns?.firstIndex { $0.id == id } ?? 0) + 1
    }
}
