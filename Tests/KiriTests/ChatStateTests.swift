import XCTest

@testable import Kiri

final class ChatStateTests: XCTestCase {
    func testBeforeFirstSampleAndPermissionTransitions() {
        let prefs = Preferences()
        var snapshot = Snapshot()
        for kind in [Kind.slack, .discord] {
            XCTAssertEqual(snapshot.chatPlaceholder(kind), NoticeState.idle.message)
            snapshot.chatStates[kind] = ChatState(kind, options: prefs, monitor: .needsPermission)
            XCTAssertTrue(snapshot.chatPlaceholder(kind).contains("アクセシビリティ"))
            snapshot.chatStates[kind] = ChatState(kind, options: prefs, monitor: .waiting)
            XCTAssertTrue(snapshot.chatPlaceholder(kind).contains("新しい通知"))
            snapshot.entries[kind] = []
            XCTAssertTrue(snapshot.chatPlaceholder(kind).contains("許可済み"))
            snapshot.badges[kind] = "2"
            XCTAssertEqual(snapshot.chatPlaceholder(kind), "Dock のバッジ  2")
            snapshot.chatStates[kind] = .local(.needsPermission)
            XCTAssertFalse(snapshot.chatPlaceholder(kind).contains("バッジ"))
            snapshot.badges[kind] = nil
            snapshot.chatStates[kind] = .local(.limited)
            XCTAssertTrue(snapshot.chatPlaceholder(kind).contains("再試行"))
        }
    }

    @MainActor func testIdleModesDoNotStartChatReadersOrShowSetupForLocal() {
        let data = LiveData()
        var prefs = Preferences()
        prefs.energy = .normal
        prefs.setMode(.off, for: .discord)
        prefs.setMode(.api, for: .slack)
        data.update([.slack, .discord], options: prefs)
        XCTAssertEqual(data.snapshot.chatStates[.slack], .apiMissing)
        XCTAssertEqual(data.snapshot.chatStates[.discord], .off)
        XCTAssertTrue(data.snapshot.chatPlaceholder(.discord).contains("オフ"))
        XCTAssertTrue(data.snapshot.chatPlaceholder(.slack).contains("チャンネル"))
        XCTAssertFalse(data.scheduled)
        data.snapshot.entries[.slack] = [Entry(title: "test")]
        data.snapshot.badges[.slack] = "3"
        prefs.setMode(.local, for: .slack)
        data.update([], options: prefs)
        XCTAssertNil(data.snapshot.badges[.slack])
        XCTAssertNil(data.snapshot.entries[.slack])
        XCTAssertEqual(data.snapshot.chatStates[.slack], .local(.idle))
        XCTAssertFalse(data.scheduled)
    }

    func testAPIStatusReflectsConnectionAndErrors() {
        var prefs = Preferences()
        prefs.slack = "C12345678"
        let state = ChatState(.slack, options: prefs, monitor: .needsPermission)
        XCTAssertEqual(state, .api)
        XCTAssertEqual(state.placeholder(badge: nil, error: nil, loaded: true), "新着はありません")
        XCTAssertEqual(state.placeholder(badge: nil, error: "接続失敗", loaded: false), "接続失敗")
        XCTAssertEqual(state.placeholder(badge: nil, error: nil, loaded: false), "メッセージを取得しています")
    }
}
