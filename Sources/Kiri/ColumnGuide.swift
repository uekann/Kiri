import SwiftUI

/// Keep transient drag feedback outside the project. Only the final drop writes to the saved layout.
struct SlotDrag {
    let id: UUID
    let cursor: CGPoint
    let offset: CGSize
    let proposed: CGRect

    init(slot: Slot, area: CGRect, gesture: DragGesture.Value) {
        id = slot.id
        offset = gesture.translation
        cursor = CGPoint(
            x: (gesture.location.x - area.minX) / area.width, y: (gesture.location.y - area.minY) / area.height)
        var result = slot.rect.offsetBy(dx: offset.width / area.width, dy: offset.height / area.height)
        if abs(result.midX - 0.5) < 0.006 { result.origin.x = (1 - result.width) / 2 }
        if abs(result.midY - 0.5) < 0.006 { result.origin.y = (1 - result.height) / 2 }
        proposed = result
    }
}

struct ColumnGuide: View {
    @ObservedObject var studio: Studio
    let column: WidgetColumn
    let area: CGRect
    let drag: SlotDrag?

    var body: some View {
        let b = column.bounds
        let over = drag.map { b.contains($0.cursor) } ?? false
        let selected = studio.current.slots.contains { $0.columnID == column.id && $0.id == studio.selected }
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.sea.opacity(over ? 0.18 : (selected ? 0.055 : 0.018)))
            .overlay(
                RoundedRectangle(cornerRadius: 6).stroke(
                    Color.sea.opacity(over || selected ? 1 : 0.7),
                    style: StrokeStyle(lineWidth: over ? 2 : 1, dash: [5, 4]))
            )
            .frame(width: area.width * b.width, height: area.height * b.height)
            .position(x: area.minX + area.width * b.midX, y: area.minY + area.height * b.midY)
    }
}

struct ColumnHandle: View {
    @ObservedObject var studio: Studio
    let column: WidgetColumn
    let area: CGRect
    @State private var start: CGPoint?

    var body: some View {
        let number = studio.current.columnNumber(column.id)
        HStack(spacing: 3) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            Text("列\(number)")
        }.font(.system(size: 10, weight: .bold)).foregroundStyle(Color.sea)
            .padding(.horizontal, 7).frame(height: 20)
            .background(Color.shell.opacity(0.94), in: Capsule())
            .overlay(Capsule().stroke(Color.sea.opacity(0.6)))
            .contentShape(Rectangle())
            .accessibilityLabel("縦リスト\(number)を移動")
            .help("ドラッグで列全体を移動します。ウィジェット単体の移動は枠の中から始めてください。")
            .onTapGesture { studio.selected = studio.current.members(of: column.id).first?.id }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("screen")).onChanged { value in
                    if start == nil { start = column.origin }
                    guard let start else { return }
                    var moved = column
                    moved.origin = CGPoint(
                        x: start.x + value.translation.width / area.width,
                        y: start.y + value.translation.height / area.height)
                    var copy = studio.current
                    if copy.configure(moved) { studio.current = copy }
                }.onEnded { _ in start = nil }
            )
            .position(
                x: area.minX + column.origin.x * area.width + 23,
                y: max(12, area.minY + column.origin.y * area.height - 11))
    }
}

struct InsertionGuide: View {
    let layout: Layout
    let column: WidgetColumn
    let area: CGRect
    let drag: SlotDrag
    var body: some View {
        let index = layout.dropIndex(in: column, excluding: drag.id, at: drag.cursor.y)
        let items = layout.members(of: column.id, excluding: drag.id)
        let top = index > 0 ? items[index - 1].rect.maxY : column.origin.y
        let bottom = index < items.count ? items[index].rect.minY : min(column.bounds.maxY, top + 0.025)
        let allowed = canInsert(at: index)
        let color = allowed ? Color.sea : Color(red: 1, green: 0.52, blue: 0.43)
        let x = area.minX + column.bounds.midX * area.width
        let y = area.minY + (top + bottom) * area.height / 2
        ZStack {
            Capsule().fill(color).frame(width: area.width * column.width + 6, height: 3).position(x: x, y: y)
            Text(allowed ? "ここに挿入" : "高さの上限を超えます")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(Color.shell)
                .padding(.horizontal, 8).frame(height: 20).background(color, in: Capsule())
                .position(x: x, y: y)
        }
    }
    private func canInsert(at index: Int) -> Bool {
        var copy = layout
        return copy.insert(drag.id, into: column.id, at: index)
    }
}
