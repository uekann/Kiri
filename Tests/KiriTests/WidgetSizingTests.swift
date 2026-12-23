import XCTest

@testable import Kiri

final class WidgetSizingTests: XCTestCase {
    private var blank: Layout {
        Layout(id: "custom", name: "テスト", wallpaper: "grove", effects: Effects(), theme: Theme(), slots: [])
    }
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

    func testColumnWidthWinsOverPeersAndOldSizes() throws {
        var layout = blank
        let peer = Slot(.gravityLimits, 0.05, 0.1, 0.28, 0.27)
        let disk = Slot(.disk, 0.60, 0.28, 0.18, 0.09)
        layout.slots = [peer, disk]
        layout.slots[1].rememberedSizes = ["detailedQuota": CGSize(width: 0.4, height: 0.3)]
        XCTAssertTrue(layout.replace(disk.id, with: .gravityLimits))
        XCTAssertEqual(layout.slots[1].rect.minX, disk.rect.minX)
        XCTAssertEqual(layout.slots[1].rect.width, disk.rect.width)
        XCTAssertGreaterThan(layout.slots[1].rect.height, disk.rect.height)
        XCTAssertEqual(layout.slots[0], peer)
    }

    func testGardenDiskToAntigravityStaysInRightColumnWithoutExistingCopy() throws {
        var layout = Layout.presets[0]
        let i = try XCTUnwrap(layout.slots.firstIndex { $0.kind == .disk })
        let disk = layout.slots[i]
        let quota = try XCTUnwrap(layout.slots.first { $0.kind == .limits })
        XCTAssertTrue(layout.replace(disk.id, with: .gravityLimits))
        let r = layout.slots[i].rect
        XCTAssertEqual(r.minX, disk.rect.minX)
        XCTAssertEqual(r.maxX, disk.rect.maxX)
        XCTAssertGreaterThan(r.height, disk.rect.height)
        XCTAssertGreaterThan(r.minY, quota.rect.maxY)
        XCTAssertTrue(layout.replace(disk.id, with: .disk))
        XCTAssertEqual(layout.slots[i].rect.midY, disk.rect.midY, accuracy: 0.00001)
        XCTAssertEqual(layout.slots[i].rect.size, disk.rect.size)
    }

    func testEveryPresetReplacementPreservesIdentityBoundsAndNeighbors() {
        for layout in Layout.presets {
            for slot in layout.slots {
                for kind in Kind.allCases {
                    var copy = layout
                    let note = "\(layout.id) \(slot.kind) -> \(kind)"
                    let unchanged = layout.slots.filter { $0.id != slot.id }
                    XCTAssertTrue(copy.replace(slot.id, with: kind), note)
                    XCTAssertEqual(copy.slots.filter { $0.id != slot.id }, unchanged, note)
                    guard let changed = copy.slots.first(where: { $0.id == slot.id }) else {
                        XCTFail(note)
                        continue
                    }
                    XCTAssertEqual(changed.kind, kind, note)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(changed.rect), note)
                    XCTAssertFalse(unchanged.contains(where: { $0.rect.intersects(changed.rect) }), note)
                    XCTAssertEqual(changed.rect.minX, slot.rect.minX, note)
                    XCTAssertEqual(changed.rect.maxX, slot.rect.maxX, note)
                    for neighbor in unchanged
                    where neighbor.rect.maxX > slot.rect.minX && neighbor.rect.minX < slot.rect.maxX {
                        if neighbor.rect.maxY <= slot.rect.minY {
                            XCTAssertLessThanOrEqual(neighbor.rect.maxY, changed.rect.minY, note)
                        } else {
                            XCTAssertGreaterThanOrEqual(neighbor.rect.minY, changed.rect.maxY, note)
                        }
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
        var layout = blank
        let slot = Slot(.memory, 0.4, 0.4, 0.22, 0.07)
        layout.slots = [slot]
        layout.replace(slot.id, with: .agenda)
        XCTAssertEqual(layout.slots[0].rect.midY, slot.rect.midY, accuracy: 0.0001)
        XCTAssertEqual(layout.slots[0].rect.midX, slot.rect.midX, accuracy: 0.0001)
        XCTAssertEqual(layout.slots[0].rect.width, slot.rect.width)
        XCTAssertEqual(layout.slots[0].rect.height, Kind.agenda.sizing.preferred.height)
        let adjusted = CGRect(x: 0.32, y: 0.25, width: 0.36, height: 0.37)
        layout.slots[0].placeManually(adjusted)
        layout.replace(slot.id, with: .slack)
        XCTAssertEqual(layout.slots[0].rect, adjusted)
        layout.replace(slot.id, with: .cpu)
        XCTAssertEqual(layout.slots[0].rect.width, adjusted.width)
        XCTAssertEqual(layout.slots[0].rect.height, Kind.cpu.sizing.preferred.height)
        let bytes = try JSONEncoder().encode(layout)
        var restored = try JSONDecoder().decode(Layout.self, from: bytes)
        restored.replace(slot.id, with: .discord)
        XCTAssertEqual(restored.slots[0].rect.size, adjusted.size)
        XCTAssertEqual(restored.slots[0].rect.midX, adjusted.midX, accuracy: 0.0001)
        restored.replace(slot.id, with: .discord, reset: true)
        XCTAssertEqual(restored.slots[0].rect.width, adjusted.width)
        XCTAssertEqual(restored.slots[0].rect.height, Kind.discord.sizing.preferred.height)
    }
    func testNoSpaceLeavesOriginalIntact() {
        var layout = blank
        let slot = Slot(.battery, 0, 0, 0.12, 0.06)
        layout.slots = [slot, Slot(.agenda, 0, 0.07, 1, 0.93)]
        let original = layout
        XCTAssertFalse(layout.replace(slot.id, with: .month))
        XCTAssertEqual(layout, original)
    }
}

extension WidgetSizingTests {
    func testNineGridSizesAndUnobstructedResize() throws {
        var layout = blank
        let slot = Slot(.mail, 0.4, 0.45, 0.2, 0.1)
        layout.slots = [slot]
        var sizes = Set<String>()
        for width in 1...3 {
            for height in 1...3 {
                XCTAssertTrue(layout.resize(slot.id, width: width, height: height))
                sizes.insert(String(describing: layout.slots[0].rect.size))
            }
        }
        XCTAssertEqual(sizes.count, 9)
        layout.slots = [slot, Slot(.cpu, 0.61, 0.45, 0.1, 0.1)]
        let before = layout
        XCTAssertFalse(layout.resize(slot.id, width: 3, height: 1))
        XCTAssertEqual(layout, before)
    }

    func testColumnReflowCapacityPersistenceAndRemoval() throws {
        var layout = blank
        let top = try XCTUnwrap(layout.createColumn(startingWith: .disk))
        var list = try XCTUnwrap(layout.columns?.first)
        list.gap = 1
        XCTAssertTrue(layout.configure(list))
        let middle = try XCTUnwrap(layout.append(.limits, to: list.id))
        let bottom = try XCTUnwrap(layout.append(.gravityLimits, to: list.id))
        XCTAssertTrue(layout.replace(top, with: .gravityLimits))
        XCTAssertEqual(layout.slots[1].rect.minY - layout.slots[0].rect.maxY, WidgetGrid.unit, accuracy: 0.00001)
        XCTAssertEqual(layout.slots[2].rect.maxY, list.bounds.maxY, accuracy: 0.00001)
        XCTAssertTrue(layout.slots.allSatisfy { $0.rect.width == WidgetGrid.width(2) })
        let full = layout
        XCTAssertNil(layout.append(.memory, to: list.id))
        XCTAssertFalse(layout.replace(middle, with: .month))
        XCTAssertEqual(layout, full)
        let data = try JSONEncoder().encode(layout)
        layout = try JSONDecoder().decode(Layout.self, from: data)
        XCTAssertEqual(layout, full)
        layout.removeSlot(middle)
        XCTAssertEqual(layout.slots[1].id, bottom)
        XCTAssertEqual(layout.slots[1].rect.minY - layout.slots[0].rect.maxY, WidgetGrid.unit, accuracy: 0.00001)
        list.widthTier = 3
        list.origin = CGPoint(x: 0, y: 0.04)
        XCTAssertTrue(layout.configure(list))
        XCTAssertTrue(layout.slots.allSatisfy { $0.rect.width == WidgetGrid.width(3) && $0.rect.minX == 0 })
        let frames = layout.slots.map(\.rect)
        layout.ungroup(list.id)
        XCTAssertEqual(layout.slots.map(\.rect), frames)
        XCTAssertTrue(layout.slots.allSatisfy { $0.columnID == nil })
    }
}
