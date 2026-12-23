import AppKit
import Carbon.HIToolbox
import SwiftUI

@main
struct Kiri {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--kiri-claude"
            || CommandLine.arguments.dropFirst().first == "--kiri-claude-forward"
        {
            ClaudeStatus.capture(forward: CommandLine.arguments[1] == "--kiri-claude-forward")
            return
        }
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var studio: Studio!
    private var item: NSStatusItem!
    private var window: NSWindow!
    private var pending: URL?
    private var terminateSource: DispatchSourceSignal?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
            let existing = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0 != NSRunningApplication.current && !$0.isTerminated })
        {
            existing.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        // Route termination through AppKit so playback and pending writes are cleaned up.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminateSource = source
        studio = Studio()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "sun.haze.fill", accessibilityDescription: "Kiri")
        item.button?.toolTip = "Kiri"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        makeMenus()
        KiriUpdates.shared.indicatorChanged = { [weak self] hasUpdate in
            self?.item.button?.image = NSImage(
                systemSymbolName: hasUpdate ? "arrow.down.circle.fill" : "sun.haze.fill",
                accessibilityDescription: hasUpdate ? "Kiri の更新があります" : "Kiri")
            self?.item.button?.toolTip = hasUpdate ? "Kiri の更新があります" : "Kiri"
        }
        KiriUpdates.shared.start()
        studio.start()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin =
            event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
        let background = atLogin || CommandLine.arguments.contains("--background")
        if !background || studio.library.active == nil { show() }
        if let pending {
            studio.importPhoto(pending)
            self.pending = nil
        }
    }
    private func makeMenus() {
        let main = NSMenu()
        let app = NSMenuItem()
        main.addItem(app)
        let about = NSMenu()
        about.addItem(withTitle: "Kiri のアップデートを確認…", action: #selector(checkForUpdate), keyEquivalent: "").target =
            self
        about.addItem(withTitle: "Kiri を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = about
        let edit = NSMenuItem()
        main.addItem(edit)
        let actions = NSMenu(title: "編集")
        actions.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        actions.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        actions.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        actions.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        actions.addItem(withTitle: "すべて選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = actions
        let window = NSMenuItem()
        main.addItem(window)
        let windows = NSMenu(title: "ウインドウ")
        windows.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.submenu = windows
        NSApp.mainMenu = main
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.target = self
        }
        add("Kiri を開く…", #selector(show), ",")
        add("画像を読み込む…", #selector(imageFile))
        if studio.library.active?.widgets == true {
            add(studio.paused ? "ウィジェットを再表示" : "ウィジェットを非表示", #selector(toggle))
        }
        add("データを更新", #selector(refresh))
        add(KiriUpdates.shared.title, #selector(checkForUpdate))
        menu.addItem(.separator())
        add("Kiri を終了", #selector(quit), "q")
    }
    @objc func show() {
        guard let studio else { return }
        if window == nil {
            let size = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
            let frame = NSRect(x: 0, y: 0, width: min(1280, size.width - 52), height: min(855, size.height - 52))
            window = NSWindow(
                contentRect: frame,
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.title = "Kiri"
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(rgb: 0x161719)
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.managed, .fullScreenPrimary]
            let host = NSHostingView(rootView: StudioView(studio: studio).ignoresSafeArea())
            host.sizingOptions = []
            window.contentView = host
            window.minSize = NSSize(width: 990, height: 650)
            window.center()
            window.setFrameAutosaveName("KiriStudio")
            studio.editor = window
            window.delegate = self
            studio.previewSoon()
        }
        // A menu-bar accessory does not own the main menu. Activate after the status menu finishes tracking.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            guard let editor = self?.window, editor.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            editor.makeKeyAndOrderFront(nil)
        }
        studio.refreshVisible()
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        studio.replacing = nil
        studio.closePreview()
        NSApp.setActivationPolicy(.accessory)
        window = nil
    }
    @MainActor @objc private func checkForUpdate() { KiriUpdates.shared.check() }
    @objc private func toggle() { studio.paused.toggle() }
    @objc private func refresh() { studio.refreshVisible(force: true) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func imageFile() {
        show()
        studio.pickPhoto()
    }
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let studio {
            show()
            studio.importPhoto(url)
        } else {
            pending = url
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        studio?.hub.playback.stop()
        studio?.save()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
