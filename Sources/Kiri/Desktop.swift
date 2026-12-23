import AppKit
import Combine
import UniformTypeIdentifiers

final class TilePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    let tile: WidgetView
    init(_ slot: Slot, display: Display, layout: Layout, data: LiveData, redact: Bool, interactive: Bool) {
        let rect = slot.frame(in: layout.contentArea(display.area))
        let global = CGRect(
            x: display.frame.minX + rect.minX, y: display.frame.maxY - rect.maxY,
            width: rect.width, height: rect.height
        ).integral
        tile = WidgetView(frame: CGRect(origin: .zero, size: global.size))
        super.init(
            contentRect: global, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        canHide = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let playback = interactive && [.spotify, .music, .playing].contains(slot.kind)
        ignoresMouseEvents = !playback
        if playback { level = NSWindow.Level(rawValue: -21) }
        tile.bind(data, slot.kind, layout.theme, redact: redact, interactive: playback)
        contentView = tile
        setFrame(global, display: false)
        orderFrontRegardless()
    }
}

enum Pane: String, CaseIterable {
    case layout = "配置"
    case wallpaper = "壁紙"
    case display = "画面"
    case sources = "連携"
    var icon: String {
        switch self {
        case .layout: return "square.grid.2x2"
        case .wallpaper: return "photo"
        case .display: return "display.2"
        case .sources: return "link"
        }
    }
}
final class Studio: ObservableObject {
    @Published var library: Library {
        didSet {
            saveSoon()
            if oldValue.sources != library.sources {
                let controls = oldValue.sources.playerAccess != library.sources.playerAccess
                DispatchQueue.main.async { [weak self] in
                    if controls { self?.buildPanels() }
                    self?.refreshVisible()
                }
            }
        }
    }
    @Published var displays: [Display] = Display.connected()
    @Published var previewID = ""
    @Published var selected: UUID?
    @Published var replacing: UUID?
    @Published var pane: Pane = .layout
    @Published var status = ""
    @Published var error = ""
    @Published var busy = false
    @Published var paused = false { didSet { buildPanels() } }
    @Published var preview: CGImage?
    @Published var pinPhoto = false
    @Published var editing = false
    let hub = LiveData()
    weak var editor: NSWindow?
    private var panels = [TilePanel]()
    private var observers = Set<AnyCancellable>()
    private var saveWork: DispatchWorkItem?
    private var previewWork: DispatchWorkItem?
    private var previewVersion = 0
    private var request = 0
    private var asleep = false
    private var locked = false
    private var canSave = true
    var display: Display {
        displays.first { $0.id == previewID } ?? displays.first
            ?? Display(
                id: "", name: "内蔵", frame: CGRect(x: 0, y: 0, width: 1710, height: 1107), scale: 2,
                millimeters: .zero, bar: 34, builtin: true, main: true)
    }
    var current: Layout {
        get { library.draft.current }
        set { library.draft.current = newValue }
    }
    var hasWidgetter: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.villow.wgt").isEmpty
    }
    var previewWidgets: Bool {
        let draft = library.draft
        return pane == .display ? draft.showsWidgets(display) : draft.widgets
    }
    var previewLayout: Layout {
        pane == .display ? library.draft.previewLayout(on: display, screens: displays) : current
    }
    private var previewKinds: Set<Kind> {
        guard previewWidgets else { return [] }
        let redact = library.draft.hidePrivate && !display.builtin
        return Set(previewLayout.slots.compactMap { redact && $0.kind.privateData ? nil : $0.kind })
    }
    var hasChanges: Bool { library.draft != library.active }
    init() {
        do { library = try Storage.load() } catch {
            library = Library()
            canSave = false
            self.error = "設定を読み込めませんでした。元のファイルを保護するため、保存を停止しました。\n" + error.localizedDescription
        }
        if !canSave { return }
        observe()
    }
    func start() {
        if library.active != nil || !library.managed.isEmpty { reconcile() }
        buildPanels()
        saveSoon()
    }
    private func observe() {
        let events = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
        ] {
            events.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] note in
                self?.asleep =
                    note.name == NSWorkspace.screensDidSleepNotification
                    || note.name == NSWorkspace.willSleepNotification
                self?.refreshVisible()
            }.store(in: &observers)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().publisher(for: Notification.Name(name)).receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.locked = name.hasSuffix("Locked")
                    self?.refreshVisible()
                }.store(in: &observers)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(750), scheduler: RunLoop.main).sink { [weak self] _ in
                guard let self else { return }
                let screens = Display.connected()
                guard screens != self.displays, !screens.isEmpty else { return }
                self.displays = screens
                if !screens.contains(where: { $0.id == self.previewID }) { self.previewID = "" }
                self.buildPanels()
                self.previewSoon()
                self.reconcile()
            }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refreshVisible() }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .debounce(for: .milliseconds(180), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refreshVisible() }.store(in: &observers)
        let inputs = Publishers.CombineLatest3($library.map { $0.draft }, $previewID, $pane)
        let layouts = inputs.map { [weak self] (project: Project, id: String, pane: Pane) -> Layout in
            guard let self, pane == .display else { return project.current }
            let screen = self.displays.first(where: { $0.id == id }) ?? self.display
            return project.previewLayout(on: screen, screens: self.displays)
        }
        layouts.removeDuplicates { lhs, rhs in
            lhs.wallpaper == rhs.wallpaper && lhs.effects == rhs.effects
        }.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.previewSoon() }.store(in: &observers)
        inputs.map { [weak self] project, id, pane -> Set<Kind> in
            guard let self, project.widgets else { return [] }
            let screen = self.displays.first(where: { $0.id == id }) ?? self.display
            if pane == .display && !project.showsWidgets(screen) { return [] }
            let layout = pane == .display ? project.layout(on: screen) : project.current
            let redact = project.hidePrivate && !screen.builtin
            return Set(layout.slots.compactMap { redact && $0.kind.privateData ? nil : $0.kind })
        }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshVisible() }.store(in: &observers)
    }
    func saveSoon() {
        saveWork?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: job)
    }
    func save() {
        guard canSave else { return }
        do { try Storage.save(library) } catch { self.error = error.localizedDescription }
    }
    func refreshVisible(force: Bool = false) {
        var kinds = Set<Kind>()
        if !asleep && !locked {
            if let editor, editor.isVisible, editor.occlusionState.contains(.visible), previewWidgets {
                kinds.formUnion(previewKinds)
            }
            for panel in panels where !panel.tile.hiddenContent && panel.occlusionState.contains(.visible) {
                kinds.insert(panel.tile.kind)
            }
        }
        let placed: Set<Kind> =
            asleep || locked ? [] : Set(panels.compactMap { $0.tile.hiddenContent ? nil : $0.tile.kind })
        hub.update(kinds, options: library.sources, force: force, placed: placed)
    }
    func buildPanels() {
        panels.forEach {
            $0.orderOut(nil)
            $0.close()
        }
        panels.removeAll()
        if !paused, let project = library.active, project.widgets {
            for screen in displays where project.includes(screen) {
                let layout = project.layout(on: screen)
                for slot in layout.slots {
                    let redact = project.hidePrivate && !screen.builtin && slot.kind.privateData
                    panels.append(
                        TilePanel(
                            slot, display: screen, layout: layout, data: hub, redact: redact,
                            interactive: library.sources.playerAccess))
                }
            }
        }
        refreshVisible()
    }
    func closePreview() {
        editor = nil
        previewWork?.cancel()
        previewWork = nil
        previewVersion += 1
        preview = nil
        refreshVisible()
        Renderer.queue.async { Renderer.context.clearCaches() }
    }
    func previewSoon() {
        guard editor != nil else { return }
        previewWork?.cancel()
        previewVersion += 1
        let version = previewVersion
        let layout = previewLayout
        let screen = display
        let job = DispatchWorkItem { [weak self] in
            let result = Result { try Renderer.render(layout, on: screen, maxWidth: 1840) }
            DispatchQueue.main.async {
                guard let self, version == self.previewVersion else { return }
                do { self.preview = try result.get() } catch { self.error = error.localizedDescription }
            }
        }
        previewWork = job
        Renderer.queue.asyncAfter(deadline: .now() + 0.11, execute: job)
    }
    func select(_ id: String) {
        replacing = nil
        selected = nil
        let old = current
        library.draft.selected = id
        if pinPhoto {
            current.wallpaper = old.wallpaper
            current.effects = old.effects
            current.theme.ink = old.theme.ink
            current.theme.textRGB = old.theme.textRGB
        }
        status = ""
    }
    func add(_ kind: Kind) {
        guard let id = current.addWidget(kind) else {
            error = "「\(kind.title)」を置ける空きがありません。「配置を編集」でスペースを空けてください。"
            return
        }
        selected = id
        if let list = current.slots.first(where: { $0.id == id })?.columnID {
            status = "空きのある列\(current.columnNumber(list))の末尾に追加しました。"
        } else {
            status = ""
        }
        pane = .layout
        editing = true
    }
    func replace(_ slot: Slot, with kind: Kind, reset: Bool = false) {
        var layout = current
        guard layout.replace(slot.id, with: kind, reset: reset) else {
            error = slot.columnID == nil ? "この列に十分な高さがありません。「配置を編集」で上下に空きを作ってください。" : "リストの高さの上限を超えます。上限を増やすか、間隔を狭くしてください。"
            return
        }
        current = layout
        replacing = nil
        selected = slot.id
    }
    func remove(_ slot: Slot) {
        current.removeSlot(slot.id)
        replacing = nil
        if selected == slot.id { selected = nil }
    }
    func duplicate(blank: Bool) {
        var copy = current
        copy.id = UUID().uuidString
        copy.name = blank ? "新規テンプレート" : current.name + " のコピー"
        copy.margin = current.margin
        if blank { copy.slots.removeAll(); copy.columns = nil }
        library.draft.layouts.append(copy)
        select(copy.id)
        editing = true
        pane = .layout
    }
    func resetCurrent() {
        if let base = Layout.presets.first(where: { $0.id == current.id }) {
            current = base
        } else {
            let id = current.id
            select("garden")
            library.draft.separate = library.draft.separate.filter { $0.value != id }
            library.draft.layouts.removeAll { $0.id == id }
        }
        selected = nil
    }
    func pickPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.prompt = library.autoImport ? "壁紙に設定" : "読み込む"
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.importPhoto(url) }
        }
    }
    func importPhoto(_ url: URL) {
        do {
            let key = try Storage.importPhoto(url)
            library.photos.append(key)
            let wasOriginal = current.wallpaper.hasPrefix("Original.")
            current.wallpaper = key
            if wasOriginal && current.effects.blur == 0 { current.effects.blur = 9 }
            pane = .wallpaper
            if library.autoImport { applyImportedPhoto() }
        } catch { self.error = error.localizedDescription }
    }
    func chooseWallpaper(_ key: String) {
        let replacingOriginal = current.wallpaper.hasPrefix("Original.")
        current.wallpaper = key
        if key.hasPrefix("Original.") {
            current.effects.blur = 0
        } else if replacingOriginal {
            current.effects.blur = 6
        }
        if key == "mist" {
            current.theme.ink = true
            current.effects.dim = 0
        } else if current.theme.ink {
            current.theme.ink = false
        }
    }
    func applyImportedPhoto() {
        var plan = library.active ?? library.draft
        if library.active == nil { plan.widgets = false }
        plan.wallpaper = true
        plan.usePhoto(from: current, screens: displays)
        commit(plan, message: "画像を壁紙に設定しました")
    }
    func apply() {
        guard library.draft.widgets || library.draft.wallpaper else {
            error = "ウィジェットまたは壁紙のどちらかを選択してください。"
            return
        }
        if library.draft.target == .custom && library.draft.chosen.isEmpty
            && (library.draft.widgets || !library.draft.unifiesWallpaper)
        {
            error = "対象のディスプレイを選択してください。"
            return
        }
        commit(library.draft, message: "デスクトップに適用しました")
    }
    func restore() { commit(nil, message: "表示を停止して元の壁紙に戻しました") }
    func reconcile() {
        if library.active != nil || !library.managed.isEmpty { commit(library.active, message: "", automatic: true) }
    }
    /// Prepare all images before touching the desktop. Roll back connected displays on a partial failure.
    private func commit(_ plan: Project?, message: String, automatic: Bool = false) {
        guard canSave else {
            error = "設定ファイルを確認してください。"
            return
        }
        request += 1
        let ticket = request
        let screens = displays
        busy = true
        status = ""
        let work = screens.filter { plan?.showsWallpaper($0) == true }
        Renderer.queue.async { [weak self] in
            let result = Result { () throws -> [String: URL] in
                var files = [String: URL]()
                if let plan {
                    for screen in work {
                        files[screen.id] = try autoreleasepool {
                            try Renderer.file(plan.wallpaperLayout(on: screen, screens: screens), on: screen)
                        }
                    }
                }
                return files
            }
            DispatchQueue.main.async {
                guard let self, self.request == ticket else { return }
                self.busy = false
                do {
                    let files = try result.get()
                    try self.setImages(files, for: plan, automatic: automatic)
                    if !automatic { self.paused = false } else { self.buildPanels() }
                    self.status = message
                    if let plan, !screens.contains(where: { plan.showsWidgets($0) || plan.showsWallpaper($0) }) {
                        self.status = "対象の画面が接続されると適用します"
                    }
                } catch { self.error = error.localizedDescription }
            }
        }
    }
    private func setImages(_ files: [String: URL], for plan: Project?, automatic: Bool) throws {
        let workspace = NSWorkspace.shared
        let store = DesktopImages(
            read: { display in
                guard let screen = display.screen else { throw KiriError("画面構成が変わりました。もう一度適用してください。") }
                return (workspace.desktopImageURL(for: screen), workspace.desktopImageOptions(for: screen) ?? [:])
            },
            write: { display, url, options in
                guard let screen = display.screen else { throw KiriError("ディスプレイが取り外されました。") }
                try workspace.setDesktopImageURL(url, for: screen, options: options)
            })
        library = try store.apply(
            files, plan: plan, automatic: automatic, library: library, displays: displays, save: Storage.save)
    }
}

struct DesktopImages {
    typealias Options = [NSWorkspace.DesktopImageOptionKey: Any]
    var read: (Display) throws -> (URL?, Options)
    var write: (Display, URL, Options) throws -> Void
    func apply(
        _ files: [String: URL], plan: Project?, automatic: Bool, library: Library, displays: [Display],
        save: (Library) throws -> Void
    ) throws -> Library {
        var changes = library
        changes.active = plan
        var rollback = [(Display, URL, Options)]()
        do {
            for screen in displays where files[screen.id] != nil || library.managed[screen.id] != nil {
                let id = screen.id
                let (previous, options) = try read(screen)
                let owned = library.managed[id] != nil && previous?.path == library.managed[id]
                let next: URL
                if let file = files[id] {
                    if automatic && library.managed[id] != nil && !owned { continue }
                    if previous?.path == file.path { continue }
                    if !owned {
                        guard let previous else {
                            throw KiriError("現在の壁紙を確認できません。画面の設定で「壁紙も変更する」をオフにすると、ウィジェットだけを使えます。")
                        }
                        changes.originals[id] = previous.path
                        changes.originalScaling = changes.originalScaling ?? [:]
                        changes.originalClipping = changes.originalClipping ?? [:]
                        changes.originalScaling?[id] = options[.imageScaling] as? Int
                        changes.originalClipping?[id] = options[.allowClipping] as? Bool
                    }
                    next = file
                    changes.managed[id] = file.path
                } else {
                    if plan?.includes(screen) == true { continue }
                    guard let original = changes.originals[id] else { continue }
                    changes.managed[id] = nil
                    changes.originals[id] = nil
                    guard owned else { continue }
                    guard FileManager.default.fileExists(atPath: original) else {
                        throw KiriError("元の壁紙が見つかりません。システム設定から壁紙を選んでください。")
                    }
                    next = URL(fileURLWithPath: original)
                }
                if let previous { rollback.append((screen, previous, options)) }
                var targetOptions = options
                if files[id] == nil {
                    if let saved = changes.originalScaling?[id] { targetOptions[.imageScaling] = saved }
                    if let saved = changes.originalClipping?[id] { targetOptions[.allowClipping] = saved }
                    changes.originalScaling?[id] = nil
                    changes.originalClipping?[id] = nil
                } else {
                    targetOptions[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
                    targetOptions[.allowClipping] = true
                }
                try write(screen, next, targetOptions)
            }
            try save(changes)
            return changes
        } catch {
            for (screen, previous, options) in rollback.reversed() {
                try? write(screen, previous, options)
            }
            throw error
        }
    }
}
