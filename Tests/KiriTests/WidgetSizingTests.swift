import XCTest

@testable import Kiri

final class WidgetSizingTests: XCTestCase {
    func testGardenDiskToCodexUsesTheExistingQuotaDimensions() throws {
        var layout = try XCTUnwrap(Layout.presets.first { $0.id == "garden" })
        layout.margin = 0.09
        let disk = try XCTUnwrap(layout.slots.first { $0.kind == .disk })
        let quota = try XCTUnwrap(layout.slots.first { $0.kind == .limits })
        let neighbors = layout.slots.filter { $0.id != disk.id }
        XCTAssertTrue(layout.replace(disk.id, with: .limits))
        XCTAssertEqual(layout.slots.filter { $0.id != disk.id }, neighbors)
        XCTAssertEqual(layout.slots.filter { $0.kind == .limits }.count, 2)
        let replacement = try XCTUnwrap(layout.slots.first { $0.id == disk.id })
        XCTAssertEqual(replacement.kind, .limits)
        XCTAssertEqual(replacement.rect.size, quota.rect.size)
        XCTAssertEqual(replacement.rect.midX, disk.rect.midX, accuracy: 0.0001)
        XCTAssertEqual(replacement.rect.midY, disk.rect.midY, accuracy: 0.0001)
    }

    func testMatchingAStoredOversizedCopyRecoversItsOriginalAnchor() throws {
        var layout = Layout.presets[0]
        let index = try XCTUnwrap(layout.slots.firstIndex { $0.kind == .disk })
        let original = layout.slots[index]
        let quota = try XCTUnwrap(layout.slots.first { $0.kind == .limits })
        // 1.2 saved the standard quota size and slid the copy down to make room.
        layout.slots[index].kind = .limits
        layout.slots[index].rect = CGRect(x: 0.6435, y: 0.677, width: 0.25, height: 0.185)
        layout.slots[index].anchor = original.placementCenter
        layout.slots[index].rememberedSizes = ["gauge": original.rect.size, "quota": Kind.limits.sizing.preferred]
        XCTAssertTrue(layout.replace(original.id, with: .limits))
        XCTAssertEqual(layout.slots[index].rect.size, quota.rect.size)
        XCTAssertEqual(layout.slots[index].rect.midY, original.rect.midY, accuracy: 0.0001)
        XCTAssertEqual(layout.slots[index].rememberedSizes?["quota"], quota.rect.size)
        XCTAssertTrue(layout.replace(original.id, with: .disk))
        XCTAssertEqual(layout.slots[index].rect.size, original.rect.size)
    }

    func testNearestCopyWinsOverGroupAndRememberedSize() throws {
        var layout = Layout.presets[0]
        let far = Slot(.cpu, 0.05, 0.1, 0.21, 0.07)
        let near = Slot(.cpu, 0.6, 0.1, 0.18, 0.06)
        let disk = Slot(.disk, 0.6, 0.28, 0.18, 0.09)
        layout.slots = [far, near, disk]
        XCTAssertTrue(layout.replace(disk.id, with: .cpu))
        XCTAssertEqual(layout.slots[2].rect.size, near.rect.size)
        XCTAssertEqual(Array(layout.slots.prefix(2)), [far, near])
        XCTAssertTrue(layout.replace(disk.id, with: .disk))
        XCTAssertEqual(layout.slots[2].rect.size, disk.rect.size)
        layout.slots[1].placeManually(CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.08))
        XCTAssertTrue(layout.replace(disk.id, with: .cpu))
        XCTAssertEqual(layout.slots[2].rect.size, layout.slots[1].rect.size)
    }

    func testMatchingSizeUsesTightGapsButNeverShrinksOrOverlaps() {
        var layout = Layout.presets[0]
        let quota = Slot(.limits, 0, 0, 0.33, 1)
        let source = Slot(.disk, 0.35, 0.3, 0.12, 0.09)
        layout.slots = [quota, source, Slot(.mail, 0.661, 0, 0.339, 1)]
        XCTAssertTrue(layout.replace(source.id, with: .limits))
        XCTAssertEqual(layout.slots[1].rect.size, quota.rect.size)
        XCTAssertFalse(layout.slots[1].rect.intersects(quota.rect))
        XCTAssertFalse(layout.slots[1].rect.intersects(layout.slots[2].rect))

        layout.slots = [quota, source, Slot(.mail, 0.65, 0, 0.35, 1)]
        let before = layout
        XCTAssertFalse(layout.replace(source.id, with: .limits))
        XCTAssertEqual(layout, before)
        XCTAssertNil(Slot.new(.limits, among: layout.slots))
    }

    // Any fitting rectangle can slide left and up until it reaches the boundary or another widget.
    private func hasRoom(for size: CGSize, among neighbors: [Slot]) -> Bool {
        let rects = neighbors.map(\.rect)
        for x in [0] + rects.map(\.maxX) where x + size.width <= 1 {
            for y in [0] + rects.map(\.maxY) where y + size.height <= 1 {
                let box = CGRect(origin: CGPoint(x: x, y: y), size: size)
                if !rects.contains(where: { box.intersects($0) }) { return true }
            }
        }
        return false
    }

    func testEveryPresetReplacementPreservesIdentityBoundsAndNeighbors() {
        for layout in Layout.presets {
            for slot in layout.slots {
                for kind in Kind.allCases {
                    var copy = layout
                    let note = "\(layout.id) \(slot.kind) -> \(kind)"
                    let unchanged = layout.slots.filter { $0.id != slot.id }
                    if let existing = unchanged.first(where: { $0.kind == kind }),
                        !hasRoom(for: existing.rect.size, among: unchanged)
                    {
                        XCTAssertFalse(copy.replace(slot.id, with: kind), note)
                        XCTAssertEqual(copy, layout, note)
                        continue
                    }
                    XCTAssertTrue(copy.replace(slot.id, with: kind), note)
                    XCTAssertEqual(copy.slots.filter { $0.id != slot.id }, unchanged, note)
                    guard let changed = copy.slots.first(where: { $0.id == slot.id }) else {
                        XCTFail(note)
                        continue
                    }
                    XCTAssertEqual(changed.kind, kind, note)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(changed.rect), note)
                    XCTAssertFalse(unchanged.contains(where: { $0.rect.intersects(changed.rect) }), note)
                    if let existing = unchanged.first(where: { $0.kind == kind }) {
                        XCTAssertEqual(changed.rect.size, existing.rect.size, note)
                    } else if kind.sizing == slot.kind.sizing {
                        XCTAssertEqual(changed.rect, slot.rect, note)
                    } else {
                        let preferred = kind.sizing.preferred
                        XCTAssertGreaterThanOrEqual(changed.rect.width, preferred.width * 0.699, note)
                        XCTAssertEqual(
                            changed.rect.width / changed.rect.height, preferred.width / preferred.height,
                            accuracy: 0.001, note)
                    }
                    XCTAssertTrue(copy.replace(slot.id, with: slot.kind), note)
                    let restored = copy.slots.first(where: { $0.id == slot.id })!.rect
                    XCTAssertEqual(restored.midX, slot.rect.midX, accuracy: 0.0001, note)
                    XCTAssertEqual(restored.midY, slot.rect.midY, accuracy: 0.0001, note)
                    XCTAssertEqual(restored.size, slot.rect.size, note)
                }
            }
        }
    }
    func testManualSizesSurviveSavingAndRepeatedReplacement() throws {
        var layout = Layout.presets[0]
        let slot = Slot(.memory, 0.4, 0.4, 0.22, 0.07)
        layout.slots = [slot]
        layout.replace(slot.id, with: .agenda)
        XCTAssertEqual(layout.slots[0].rect.midY, slot.rect.midY, accuracy: 0.0001)
        XCTAssertEqual(layout.slots[0].rect.midX, slot.rect.midX, accuracy: 0.0001)
        XCTAssertEqual(layout.slots[0].rect.size, Kind.agenda.sizing.preferred)
        let adjusted = CGRect(x: 0.32, y: 0.25, width: 0.36, height: 0.37)
        layout.slots[0].placeManually(adjusted)
        layout.replace(slot.id, with: .slack)
        XCTAssertEqual(layout.slots[0].rect, adjusted)
        layout.replace(slot.id, with: .cpu)
        XCTAssertEqual(layout.slots[0].rect.size, slot.rect.size)
        let bytes = try JSONEncoder().encode(layout)
        var restored = try JSONDecoder().decode(Layout.self, from: bytes)
        restored.replace(slot.id, with: .discord)
        XCTAssertEqual(restored.slots[0].rect.size, adjusted.size)
        XCTAssertEqual(restored.slots[0].rect.midX, adjusted.midX, accuracy: 0.0001)
        restored.replace(slot.id, with: .discord, reset: true)
        XCTAssertEqual(restored.slots[0].rect.size, Kind.discord.sizing.preferred)
    }
    func testNoSpaceLeavesOriginalIntact() {
        var layout = Layout.presets[0]
        let slot = Slot(.battery, 0, 0, 0.12, 0.06)
        layout.slots = [slot, Slot(.agenda, 0, 0.07, 1, 0.93)]
        let original = layout
        XCTAssertFalse(layout.replace(slot.id, with: .month))
        XCTAssertEqual(layout, original)
    }
}
