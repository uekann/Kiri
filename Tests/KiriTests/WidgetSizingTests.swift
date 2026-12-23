import XCTest

@testable import Kiri

final class WidgetSizingTests: XCTestCase {
    func testEveryPresetReplacementPreservesIdentityBoundsAndNeighbors() {
        for layout in Layout.presets {
            for slot in layout.slots {
                for kind in Kind.allCases {
                    var copy = layout
                    let note = "\(layout.id) \(slot.kind) -> \(kind)"
                    XCTAssertTrue(copy.replace(slot.id, with: kind), note)
                    let unchanged = layout.slots.filter { $0.id != slot.id }
                    XCTAssertEqual(copy.slots.filter { $0.id != slot.id }, unchanged, note)
                    guard let changed = copy.slots.first(where: { $0.id == slot.id }) else {
                        XCTFail(note)
                        continue
                    }
                    XCTAssertEqual(changed.kind, kind, note)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(changed.rect), note)
                    XCTAssertFalse(unchanged.contains(where: { $0.rect.intersects(changed.rect) }), note)
                    if kind.sizing == slot.kind.sizing {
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
