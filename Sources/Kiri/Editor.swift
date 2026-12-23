import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let sea = Color(nsColor: NSColor(rgb: 0x93E4CB))
    static let shell = Color(nsColor: NSColor(rgb: 0x161719))
    static let inspector = Color(nsColor: NSColor(rgb: 0x202124))
    static let quiet = Color.white.opacity(0.61)
}
struct PrimaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.shell)
            .padding(.horizontal, 16).frame(height: 34).background(
                Color.sea.opacity(configuration.isPressed ? 0.7 : 1),
                in: RoundedRectangle(cornerRadius: 10))
    }
}
struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 30)
            .background(
                Color.white.opacity(configuration.isPressed ? 0.14 : 0.066), in: RoundedRectangle(cornerRadius: 8))
    }
}
struct StudioView: View {
    @ObservedObject var studio: Studio
    @ObservedObject private var updates = KiriUpdates.shared
    @State private var dropping = false
    @State private var restore = false
    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    previewHeader
                    GeometryReader { geometry in
                        let frame = geometry.size
                        let w = min(frame.width, frame.height * studio.display.ratio)
                        CanvasView(studio: studio)
                            .frame(width: w, height: w / studio.display.ratio)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.1), lineWidth: 1))
                            .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    templates
                }.padding(.horizontal, 25).padding(.bottom, 18)
                Divider()
                Inspector(studio: studio).frame(width: 313).background(Color.inspector)
            }
            Divider()
            HStack(spacing: 8) {
                if studio.busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: studio.status.isEmpty ? "leaf" : "checkmark.circle").foregroundStyle(Color.sea)
                }
                Text(
                    studio.busy
                        ? "画面ごとに壁紙を生成しています…"
                        : studio.status.isEmpty ? "電力設定  ·  " + studio.library.sources.energy.rawValue : studio.status
                )
                Spacer()
                if studio.hasWidgetter && studio.library.draft.widgets {
                    Label("Widgetter が起動中です。重なる場合は Widgetter を終了してください。", systemImage: "square.on.square")
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }.font(.system(size: 11)).foregroundStyle(Color.quiet).padding(.horizontal, 23).frame(height: 34)
        }.background(Color.shell).preferredColorScheme(.dark).tint(.sea)
            .overlay {
                if dropping {
                    RoundedRectangle(cornerRadius: 18).stroke(Color.sea, lineWidth: 4).allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $dropping) { providers in
                guard let first = providers.first else { return false }
                first.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    DispatchQueue.main.async { studio.importPhoto(url) }
                }
                return true
            }
            .alert(
                "Kiri", isPresented: Binding(get: { !studio.error.isEmpty }, set: { if !$0 { studio.error = "" } })
            ) {
                Button("閉じる") { studio.error = "" }
            } message: {
                Text(studio.error)
            }
            .alert("元の壁紙に戻しますか？", isPresented: $restore) {
                Button("キャンセル", role: .cancel) {}
                Button("元に戻す") { studio.restore() }
            } message: {
                Text("Kiri のウィジェットを非表示にし、Kiri が変更した壁紙を戻します。テンプレートは残ります。")
            }
    }
    var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.haze.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.sea)
            Text("Kiri").font(.system(size: 22, weight: .bold, design: .rounded))
            Divider().frame(height: 19).padding(.horizontal, 3)
            Text(studio.current.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
            if studio.hasChanges {
                Text(studio.library.active == nil ? "プレビュー" : "未適用").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.quiet).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.white.opacity(0.075), in: Capsule())
            }
            Spacer()
            if let version = updates.available {
                Button {
                    updates.check()
                } label: {
                    Label(version + " に更新…", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SoftButton()).foregroundStyle(Color.sea)
            }
            if studio.library.active != nil {
                Button {
                    studio.paused.toggle()
                } label: {
                    Label(studio.paused ? "再表示" : "一時非表示", systemImage: studio.paused ? "eye" : "eye.slash")
                }.buttonStyle(SoftButton())
            }
            Menu {
                Button("画像を読み込む…") { studio.pickPhoto() }
                Button("データを更新") { studio.refreshVisible(force: true) }
                Button(updates.title) { updates.check() }
                if studio.library.active != nil {
                    Button("適用した設定に戻す") {
                        if let saved = studio.library.active {
                            studio.widgetPicker = nil
                            studio.library.draft = saved
                            studio.selected = nil
                        }
                    }
                    Button("元の壁紙に戻して表示を停止…") { restore = true }
                }
                Divider()
                Button("Kiri を終了") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18)).frame(width: 25)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Button {
                studio.apply()
            } label: {
                Label("デスクトップに適用", systemImage: "checkmark")
            }.buttonStyle(PrimaryStyle()).keyboardShortcut(.return, modifiers: .command).disabled(studio.busy)
        }.padding(.leading, 91).padding(.trailing, 22).frame(height: 62)
    }
    var previewHeader: some View {
        HStack(spacing: 9) {
            Image(systemName: studio.display.builtin ? "laptopcomputer" : "display").foregroundStyle(Color.quiet)
            Menu {
                ForEach(studio.displays) { screen in
                    Button(screen.name) {
                        studio.previewID = screen.id
                        studio.previewSoon()
                    }
                }
            } label: {
                Text(studio.display.builtin ? "内蔵ディスプレイ" : studio.display.name).fontWeight(.medium)
            }
            .menuStyle(.borderlessButton).fixedSize().help("プレビューに使う画面サイズを選択します")
            Text("\(Int(studio.display.frame.width)) × \(Int(studio.display.frame.height)) pt")
                .font(.system(size: 11)).foregroundStyle(Color.quiet)
            Spacer()
            Button {
                if studio.pane == .display, studio.previewLayout.id != studio.current.id {
                    studio.library.draft.selected = studio.previewLayout.id
                    studio.selected = nil
                }
                studio.editing.toggle()
                if !studio.editing { studio.selected = nil }
                studio.pane = .layout
            } label: {
                Label(studio.editing ? "編集を完了" : "配置を編集", systemImage: studio.editing ? "checkmark" : "move.3d")
                    .foregroundStyle(studio.editing ? Color.sea : Color.primary)
            }.buttonStyle(SoftButton())
        }.frame(height: 53)
    }
    var templates: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("テンプレート").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    studio.pinPhoto.toggle()
                } label: {
                    Label(studio.pinPhoto ? "壁紙を固定中" : "壁紙を固定", systemImage: studio.pinPhoto ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(
                            studio.pinPhoto ? Color.sea : Color.quiet)
                }.buttonStyle(.plain).help("次のテンプレートにも今の壁紙と加工を使います")
                Divider().frame(height: 13).padding(.horizontal, 5)
                Menu {
                    Button("現在の配置を複製") { studio.duplicate(blank: false) }
                    Button("空のテンプレートを作成") { studio.duplicate(blank: true) }
                } label: {
                    Label("新規作成", systemImage: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(
                        Color.sea)
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            GeometryReader { proxy in
                let width = max(107, (proxy.size.width - 58) / 5)
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 13) {
                            ForEach(studio.library.draft.layouts) { item in
                                Button {
                                    studio.select(item.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        Miniature(layout: item, pinned: studio.pinPhoto ? studio.current : nil).frame(
                                            width: width, height: 78
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10).inset(by: -2)
                                                .stroke(
                                                    studio.current.id == item.id ? Color.sea : .clear, lineWidth: 2))
                                        HStack(spacing: 6) {
                                            Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                            if studio.current.id == item.id {
                                                Image(systemName: "checkmark.circle.fill").font(.system(size: 11))
                                            }
                                        }.foregroundStyle(
                                            studio.current.id == item.id ? Color.sea : Color.primary.opacity(0.80))
                                    }.frame(width: width, alignment: .leading)
                                }.id(item.id).buttonStyle(.plain)
                            }
                        }.padding(3)
                    }.onChange(of: studio.current.id) { _, id in scroll.scrollTo(id) }
                }
            }.frame(height: 111)
        }.padding(.top, 19)
    }
}

struct PhotoTile: View {
    let key: String
    @State private var image: CGImage?
    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            } else {
                Color.black.opacity(0.3)
            }
        }.task(id: key) {
            let id = key
            let result = await Task.detached(priority: .utility) { Renderer.thumbnail(id, maxPixels: 380) }.value
            if !Task.isCancelled { image = result }
        }
    }
}
struct Miniature: View {
    let layout: Layout
    let pinned: Layout?
    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            let fg = Color(nsColor: NSColor(rgb: (pinned ?? layout).theme.foreground))
            ZStack(alignment: .topLeading) {
                PhotoTile(key: (pinned ?? layout).wallpaper).blur(
                    radius: min(3, (pinned ?? layout).effects.blur * 0.12))
                Color.black.opacity((pinned ?? layout).effects.dim)
                ForEach(layout.slots) { slot in
                    let rect = slot.frame(in: layout.contentArea(area))
                    Group {
                        if slot.kind == .clock {
                            Text("10:24").font(
                                .system(
                                    size: min(rect.height * 0.89, rect.width * 0.36),
                                    weight: layout.theme.thinClock ? .light : .bold))
                        } else if rect.height < 9 {
                            Capsule().fill(fg.opacity(0.83)).frame(height: 1.6).padding(.horizontal, 2)
                        } else {
                            Image(systemName: slot.kind.symbol).font(
                                .system(size: min(rect.width * 0.45, rect.height * 0.55))
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                                fg.opacity(0.16), in: RoundedRectangle(cornerRadius: 2))
                        }
                    }.frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                }
            }.foregroundStyle(fg)
        }
    }
}

struct Tile: NSViewRepresentable {
    let kind: Kind
    let theme: Theme
    let hub: LiveData
    let redact: Bool
    let controls: Bool
    func makeNSView(context: Context) -> WidgetView { WidgetView(frame: .zero) }
    func updateNSView(_ view: WidgetView, context: Context) {
        view.bind(hub, kind, theme, redact: redact, interactive: controls)
    }
}
struct CanvasView: View {
    @State private var drag: SlotDrag?

    @ObservedObject var studio: Studio
    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / studio.display.frame.width
            let layout = studio.previewLayout
            let area = layout.contentArea(studio.display.area).applying(.init(scaleX: scale, y: scale))
            ZStack(alignment: .topLeading) {
                Color.black
                if let image = studio.preview {
                    Image(decorative: image, scale: 1).resizable().frame(
                        width: proxy.size.width, height: proxy.size.height)
                }
                Color.clear.contentShape(Rectangle()).onTapGesture { studio.selected = nil }
                if studio.previewWidgets {
                    if studio.editing && studio.pane == .layout {
                        ForEach(layout.columns ?? []) { column in
                            ColumnGuide(studio: studio, column: column, area: area, drag: drag)
                                .allowsHitTesting(false)
                        }
                    }
                    ForEach(layout.slots) { slot in
                        if studio.pane == .display {
                            let frame = slot.frame(in: area)
                            Tile(
                                kind: slot.kind, theme: layout.theme, hub: studio.hub,
                                redact: studio.library.draft.hidePrivate && !studio.display.builtin
                                    && slot.kind.privateData,
                                controls: studio.library.sources.playerAccess
                            )
                            .allowsHitTesting(false).frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                        } else {
                            EditableTile(studio: studio, slot: slot, area: area, drag: $drag)
                                .zIndex(slot.id == drag?.id ? 1 : 0)
                        }
                    }
                    if studio.editing && studio.pane == .layout {
                        ForEach(layout.columns ?? []) { column in
                            ColumnHandle(studio: studio, column: column, area: area)
                                .allowsHitTesting(drag == nil)
                        }
                        if let drag, let column = layout.dropTarget(at: drag.cursor) {
                            InsertionGuide(layout: layout, column: column, area: area, drag: drag)
                                .allowsHitTesting(false).zIndex(2)
                        }
                    }
                }
            }.coordinateSpace(name: "screen")
                .onChange(of: studio.editing) { _, _ in drag = nil }
                .onChange(of: studio.current.id) { _, _ in drag = nil }
        }
    }
}
struct EditableTile: View {
    @ObservedObject var studio: Studio
    let slot: Slot
    let area: CGRect
    @Binding var drag: SlotDrag?
    @State private var resizeStart: CGRect?
    @State private var hover = false
    @GestureState private var isDragging = false
    var chosen: Bool { studio.selected == slot.id && studio.pane == .layout }
    var body: some View {
        let frame = slot.frame(in: area)
        let privacy = studio.library.draft.hidePrivate && !studio.display.builtin && slot.kind.privateData
        let offset = drag?.id == slot.id ? drag?.offset ?? .zero : .zero
        Color.clear.frame(width: frame.width, height: frame.height)
            .overlay {
                Tile(
                    kind: slot.kind, theme: studio.current.theme, hub: studio.hub, redact: privacy,
                    controls: studio.library.sources.playerAccess
                )
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .background(
                chosen ? Color.sea.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: studio.current.theme.hasRoundCorners ? 6 : 0)
            )
            .overlay(
                RoundedRectangle(cornerRadius: studio.current.theme.hasRoundCorners ? 6 : 0).stroke(
                    chosen || hover ? Color.sea : .white.opacity(studio.editing ? 0.32 : 0),
                    style: StrokeStyle(lineWidth: chosen ? 1.5 : 1, dash: studio.editing && !chosen ? [4, 3] : []))
            )
            .onHover { hover = $0 }
            .onTapGesture {
                studio.selected = slot.id
                studio.pane = .layout
            }
            .gesture(moveGesture, including: studio.editing && studio.pane == .layout ? .all : .none)
            .onChange(of: isDragging) { _, active in
                if !active && drag?.id == slot.id { drag = nil }
            }
            .overlay(alignment: .bottomTrailing) {
                if chosen && studio.editing && slot.columnID == nil {
                    Circle().fill(Color.sea).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.shell, lineWidth: 1)).padding(4)
                        .contentShape(Rectangle()).offset(x: 7, y: 7).gesture(resizeGesture)
                }
            }
            .contextMenu {
                WidgetReplacementMenu(studio: studio, slot: slot)
            }.help(slot.kind.title + "  ·  右クリックで入れ替え")
            .opacity(drag?.id == slot.id ? 0.50 : 1)
            .position(x: frame.midX + offset.width, y: frame.midY + offset.height)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("screen"))
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard studio.editing, studio.pane == .layout else { return }
                if drag == nil { studio.selected = slot.id }
                drag = SlotDrag(slot: slot, area: area, gesture: value)
            }
            .onEnded { value in
                defer { drag = nil }
                guard studio.editing, studio.pane == .layout else { return }
                let final = SlotDrag(slot: slot, area: area, gesture: value)
                var layout = studio.current
                guard layout.drop(slot.id, at: final.cursor, frame: final.proposed) else {
                    studio.status =
                        layout.dropTarget(at: final.cursor) == nil
                        ? "ほかの枠に重なるため元の位置に戻しました" : "縦リストの上限を超えるため元の位置に戻しました"
                    return
                }
                studio.status = ""
                studio.current = layout
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("screen")).onChanged { value in
            guard studio.editing, let i = studio.current.slots.firstIndex(where: { $0.id == slot.id }) else { return }
            if resizeStart == nil { resizeStart = slot.rect }
            guard var rect = resizeStart else { return }
            rect.size.width = max(0.08, min(1 - rect.minX, rect.width + value.translation.width / area.width))
            rect.size.height = max(0.045, min(1 - rect.minY, rect.height + value.translation.height / area.height))
            var layout = studio.current
            guard !layout.obstacles(excluding: slot.id).contains(where: { $0.intersects(rect) }) else { return }
            layout.slots[i].placeManually(rect)
            studio.current = layout
        }.onEnded { _ in resizeStart = nil }
    }
}
