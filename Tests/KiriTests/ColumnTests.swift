import XCTest

@testable import Kiri

final class ColumnTests: XCTestCase {
    private func legacy(_ layout: Layout) -> Layout {
        var old = layout
        old.columns = nil
        for i in old.slots.indices { old.slots[i].columnID = nil }
        return old
    }

    func testPresetsUseRealListsAndMigrateWithoutChangingAppearance() throws {
        let counts = ["garden": 2, "coast": 2, "dusk": 1, "orbit": 3, "cloud": 3, "lamplight": 3]
        for layout in Layout.presets {
            let lists = try XCTUnwrap(layout.columns)
            XCTAssertEqual(lists.count, counts[layout.id])
            var saved = legacy(layout)
            let original = saved
            saved.adoptPresetColumns()
            XCTAssertEqual(saved, layout)
            XCTAssertEqual(saved.slots.map(\.rect), original.slots.map(\.rect))
            XCTAssertEqual(saved.slots.map(\.id), original.slots.map(\.id))
            for list in lists {
                let members = saved.members(of: list.id)
                XCTAssertFalse(members.isEmpty)
                XCTAssertTrue(
                    members.allSatisfy { list.bounds.insetBy(dx: -0.00001, dy: -0.00001).contains($0.rect) })
                XCTAssertFalse(saved.obstacles(columnID: list.id).contains { $0.intersects(list.bounds) })
                var sample = saved
                XCTAssertNotNil(sample.append(.cpu, to: list.id), layout.id)
                XCTAssertEqual(sample.slots.last?.rect.width, CGFloat(list.width))
                sample.ungroup(list.id)
                sample.adoptPresetColumns()
                XCTAssertNil(sample.column(list.id))
            }
        }
    }

    func testChatWidgetsCanBeAddedToEveryPresetWithoutOverlaps() throws {
        for preset in Layout.presets {
            var layout = preset
            for kind in [Kind.slack, .discord] {
                let id = try XCTUnwrap(layout.addWidget(kind), preset.id)
                let added = try XCTUnwrap(layout.slots.first { $0.id == id })
                XCTAssertEqual(added.kind, kind)
                XCTAssertFalse(layout.slots.contains { $0.id != id && $0.rect.intersects(added.rect) })
                if let list = layout.column(added.columnID) {
                    XCTAssertEqual(layout.members(of: list.id).last?.id, id)
                } else {
                    XCTAssertFalse(layout.reservations.contains { $0.intersects(added.rect) })
                }
            }
        }
    }

    func testCustomTrackAndEditedPhotoAreNotReset() throws {
        var saved = legacy(Layout.presets[1])
        saved.slots[4].kind = .limits
        saved.slots[4].rect = CGRect(x: 0.7334, y: 0.398, width: 0.2002, height: 0.137)
        saved.wallpaper = "custom.png"
        let frames = saved.slots.map(\.rect)
        saved.adoptPresetColumns()
        XCTAssertEqual(saved.slots.map(\.rect), frames)
        XCTAssertEqual(saved.wallpaper, "custom.png")
        XCTAssertEqual(saved.slots[3].columnID, saved.slots[4].columnID)
        XCTAssertNotNil(saved.slots[4].columnID)
        var custom = legacy(saved)
        custom.id = "handmade"
        custom.adoptPresetColumns()
        XCTAssertNil(custom.columns)
        var moved = legacy(saved)
        moved.slots[4].placeManually(CGRect(x: 0.49, y: 0.38, width: 0.18, height: 0.15))
        moved.adoptPresetColumns()
        XCTAssertNil(moved.slots[4].columnID)
    }

    func testDropFreeWidgetIntoMiddleThenReorderAndRemove() throws {
        var layout = Layout.presets[0]
        let source = layout.slots[0]
        let list = try XCTUnwrap(layout.columns?.last)
        let old = layout.members(of: list.id)
        let point = CGPoint(x: list.bounds.midX, y: old[1].rect.maxY)
        XCTAssertTrue(layout.drop(source.id, at: point, frame: source.rect))
        let items = layout.members(of: list.id)
        XCTAssertEqual(items.map(\.kind), [.memory, .cpu, .weather, .limits, .disk])
        XCTAssertEqual(items[2].id, source.id)
        XCTAssertTrue(items.allSatisfy { $0.rect.width == list.width })
        XCTAssertEqual(Set(layout.slots.map(\.id)).count, layout.slots.count)
        XCTAssertTrue(layout.drop(source.id, at: list.origin, frame: source.rect))
        XCTAssertEqual(layout.members(of: list.id).first?.id, source.id)
        let size = try XCTUnwrap(layout.slots.first { $0.id == source.id }?.rect.size)
        let frame = CGRect(
            x: source.rect.midX - size.width / 2, y: source.rect.midY - size.height / 2, width: size.width,
            height: size.height)
        XCTAssertNotEqual(size, source.rect.size)
        XCTAssertTrue(layout.drop(source.id, at: source.placementCenter, frame: frame))
        let free = try XCTUnwrap(layout.slots.first { $0.id == source.id })
        XCTAssertNil(free.columnID)
        XCTAssertEqual(free.rect.size, source.rect.size)
        XCTAssertEqual(free.rect.midX, source.rect.midX, accuracy: 0.0001)
        XCTAssertEqual(free.rect.midY, source.rect.midY, accuracy: 0.0001)
        XCTAssertEqual(layout.members(of: list.id).map(\.id), old.map(\.id))
        let encoded = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(Layout.self, from: encoded), layout)
    }

    func testMoveBetweenListsIsAtomicAndKeepsOriginalIDs() throws {
        var layout = Layout.presets[0]
        let left = try XCTUnwrap(layout.columns?.first)
        let right = try XCTUnwrap(layout.columns?.last)
        let item = try XCTUnwrap(layout.members(of: left.id).last)
        let ids = Set(layout.slots.map(\.id))
        XCTAssertTrue(layout.insert(item.id, into: right.id, at: 0))
        XCTAssertEqual(layout.members(of: left.id).map(\.kind), [.playing, .network])
        XCTAssertEqual(layout.members(of: right.id).first?.id, item.id)
        XCTAssertEqual(Set(layout.slots.map(\.id)), ids)
        let before = layout
        XCTAssertFalse(layout.insert(layout.slots[2].id, into: right.id, at: 0))
        XCTAssertFalse(layout.insert(item.id, into: left.id, at: 99))
        XCTAssertFalse(layout.drop(item.id, at: CGPoint(x: 0.5, y: 0.5), frame: layout.slots[1].rect))
        XCTAssertEqual(layout, before)
        XCTAssertTrue(layout.insert(item.id, into: left.id, at: 2))
    }

    func testPackedTemplateContinuesToRespectGapAndCapacity() throws {
        var layout = Layout.presets[1]
        let column = try XCTUnwrap(layout.columns?.last)
        let tail = try XCTUnwrap(layout.append(.cpu, to: column.id))
        let top = layout.members(of: column.id)[0]
        XCTAssertTrue(layout.replace(top.id, with: .memory))
        let members = layout.members(of: column.id)
        XCTAssertEqual(members.last?.id, tail)
        XCTAssertEqual(members[0].rect.height, WidgetGrid.unit, accuracy: 0.00001)
        XCTAssertEqual(members[1].rect.minY - members[0].rect.maxY, column.gap * WidgetGrid.unit, accuracy: 0.00001)
        XCTAssertEqual(members[2].rect.minY - members[1].rect.maxY, column.gap * WidgetGrid.unit, accuracy: 0.00001)
    }

    func testOnlyMemberMovesAndWholeColumnCanStillMove() throws {
        var layout = Layout.presets[4]
        let source = try XCTUnwrap(layout.columns?.first)
        let item = try XCTUnwrap(layout.members(of: source.id).first)
        let free = CGRect(x: 0.015, y: 0.01, width: 0.20, height: 0.245)
        XCTAssertTrue(layout.drop(item.id, at: free.origin, frame: free))
        XCTAssertNil(layout.column(source.id))
        var list = try XCTUnwrap(layout.columns?.first)
        let previous = layout.members(of: list.id)
        list.origin.x += 0.01
        XCTAssertTrue(layout.configure(list))
        for (a, b) in zip(previous, layout.members(of: list.id)) {
            XCTAssertEqual(a.rect.minX + 0.01, b.rect.minX, accuracy: 0.0001)
            XCTAssertEqual(a.rect.size, b.rect.size)
        }
    }
}
