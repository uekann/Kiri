import XCTest

@testable import Kiri

final class WidgetPickerTests: XCTestCase {
    func testAddAndAppendAreDistinctInEditedTemplate() throws {
        var layout = Layout.presets[0]
        layout.slots.removeAll { $0.kind == .battery || $0.kind == .network }
        let list = try XCTUnwrap(layout.columns?.first)
        let before = layout.slots
        let network = try WidgetPickerTarget.add.apply(.network, to: &layout)
        XCTAssertEqual(Array(layout.slots.dropLast()), before)
        XCTAssertEqual(layout.slots.last?.id, network)
        XCTAssertNil(layout.slots.last?.columnID)
        let battery = try WidgetPickerTarget.append(list.id).apply(.battery, to: &layout)
        XCTAssertEqual(layout.members(of: list.id).last?.id, battery)
        XCTAssertEqual(layout.slots.count, before.count + 2)
    }

    func testFullColumnAllowsRetryWithoutChangingOtherSlots() throws {
        var layout = Layout.presets[0]
        let list = try XCTUnwrap(layout.columns?.last)
        let destination = WidgetPickerTarget.append(list.id)
        let before = layout
        XCTAssertThrowsError(try destination.apply(.month, to: &layout))
        XCTAssertEqual(layout, before)
        XCTAssertTrue(destination.isAvailable(in: layout))
        let id = try destination.apply(.cpu, to: &layout)
        XCTAssertEqual(layout.members(of: list.id).last?.id, id)
        layout.ungroup(list.id)
        XCTAssertFalse(destination.isAvailable(in: layout))
    }

    func testNewColumnAndReplacementTrackIDsInsteadOfRowNumbers() throws {
        var layout = Layout.presets[2]
        let first = try WidgetPickerTarget.newColumn.apply(.memory, to: &layout)
        let list = try XCTUnwrap(layout.slots.first { $0.id == first }?.columnID)
        let second = try WidgetPickerTarget.append(list).apply(.battery, to: &layout)
        let destination = WidgetPickerTarget.replace(second)
        XCTAssertTrue(layout.insert(second, into: list, at: 0))
        XCTAssertTrue(destination.isAvailable(in: layout))
        let changed = try destination.apply(.cpu, to: &layout)
        XCTAssertEqual(changed, second)
        XCTAssertEqual(layout.members(of: list).map(\.kind), [.cpu, .memory])
        layout.removeSlot(changed)
        XCTAssertFalse(destination.isAvailable(in: layout))
    }
}
