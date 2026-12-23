import Foundation

extension Layout {
    // Match the original tracks by geometry. Slot IDs and kinds in a saved layout can differ from the preset.
    // Empty arrays indicate an explicit ungroup, so only pre-list layouts (nil) are upgraded.
    mutating func adoptPresetColumns() {
        guard columns == nil, !slots.contains(where: { $0.columnID != nil }) else { return }
        let tracks: [(x: Double, width: Double)]
        switch id {
        case "garden": tracks = [(0.145, 0.166), (0.677, 0.183)]
        case "coast": tracks = [(0.064, 0.36), (0.734, 0.201)]
        case "dusk": tracks = [(0.094, 0.342)]
        case "orbit": tracks = [(0.065, 0.30), (0.382, 0.292), (0.692, 0.24)]
        case "cloud": tracks = [(0.13, 0.217), (0.365, 0.29), (0.673, 0.21)]
        case "lamplight": tracks = [(0.055, 0.284), (0.358, 0.284), (0.661, 0.284)]
        default: return
        }
        columns = []
        for track in tracks {
            let members = slots.indices.filter { index in
                let item = slots[index]
                return item.columnID == nil && abs(item.rect.midX - (track.x + track.width / 2)) < 0.003
                    && abs(item.rect.width - track.width) < 0.003
            }
            guard let first = members.first, let last = members.last,
                zip(members, members.dropFirst()).allSatisfy({ slots[$0].rect.maxY <= slots[$1].rect.minY })
            else { continue }
            let x = members.map { slots[$0].rect.minX }.min()!
            let right = members.map { slots[$0].rect.maxX }.max()!
            let y = slots[first].rect.minY
            let rest = slots.indices.filter { !members.contains($0) }.map { slots[$0].rect } + reservations
            // Use the same column identity in both saved projects. Do not resize or move a single widget on load.
            var list = WidgetColumn(
                id: slots[first].id, origin: CGPoint(x: x, y: y), widthTier: 0, templateWidth: right - x)
            for limit in (1...13).reversed() {
                list.capacity = limit
                if list.bounds.maxY > 1 + 1e-9 || list.bounds.maxY < slots[last].rect.maxY - 1e-9 { continue }
                guard !rest.contains(where: { list.bounds.intersects($0) }) else { continue }
                columns?.append(list)
                for index in members { slots[index].columnID = list.id }
                break
            }
        }
    }
}
