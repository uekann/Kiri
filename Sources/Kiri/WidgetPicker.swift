import SwiftUI

/// Store IDs rather than array positions. The canvas remains editable while the picker is open.
enum WidgetPickerTarget: Hashable {
    case add, newColumn
    case append(UUID)
    case replace(UUID)

    func isAvailable(in layout: Layout) -> Bool {
        switch self {
        case .add, .newColumn: return true
        case .append(let id): return layout.column(id) != nil
        case .replace(let id): return layout.slots.contains { $0.id == id }
        }
    }

    func apply(_ kind: Kind, to layout: inout Layout, reset: Bool = false) throws -> UUID {
        switch self {
        case .add:
            guard let id = layout.addWidget(kind) else {
                throw KiriError("「\(kind.title)」を置ける空きがありません。「配置を編集」でスペースを空けてください。")
            }
            return id
        case .newColumn:
            guard let id = layout.createColumn(startingWith: kind) else {
                throw KiriError("縦リストを置ける空きがありません。空のテンプレートでも作成できます。")
            }
            return id
        case .append(let list):
            guard let id = layout.append(kind, to: list) else {
                throw KiriError("リストの高さの上限を超えます。上限を増やすか、間隔を狭くしてください。")
            }
            return id
        case .replace(let id):
            guard layout.replace(id, with: kind, reset: reset) else {
                let inList = layout.slots.first { $0.id == id }?.columnID != nil
                throw KiriError(
                    inList ? "リストの高さの上限を超えます。上限を増やすか、間隔を狭くしてください。" : "この列に十分な高さがありません。「配置を編集」で上下に空きを作ってください。")
            }
            return id
        }
    }
}

extension Studio {
    func chooseWidget(_ kind: Kind, for target: WidgetPickerTarget, reset: Bool = false) {
        var layout = current
        guard target.isAvailable(in: layout) else {
            widgetPicker = nil
            return
        }
        do {
            let id = try target.apply(kind, to: &layout, reset: reset)
            current = layout
            selected = id
            widgetPicker = nil
            if target == .add || target == .newColumn {
                pane = .layout
                editing = true
            }
            if target == .add, let list = layout.slots.first(where: { $0.id == id })?.columnID {
                status = "空きのある列\(layout.columnNumber(list))の末尾に追加しました。"
            } else {
                status = ""
            }
        } catch {
            // Preserve the query and destination so the user can try a smaller widget.
            self.error = error.localizedDescription
        }
    }
}

/// A normal view in the inspector survives focus changes and preview redraws. Only the rows scroll.
struct WidgetPicker: View {
    @ObservedObject var studio: Studio
    let target: WidgetPickerTarget
    @State private var query = ""

    private var replacement: Slot? {
        guard case .replace(let id) = target else { return nil }
        return studio.current.slots.first { $0.id == id }
    }

    private var results: [Kind] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Kind.allCases.filter { text.isEmpty || $0.title.localizedCaseInsensitiveContains(text) }
    }

    @ViewBuilder private var heading: some View {
        switch target {
        case .add, .newColumn:
            Heading("ウィジェットを追加")
            Picker("追加方法", selection: Binding(get: { target }, set: { studio.widgetPicker = $0 })) {
                Text("自動配置").tag(WidgetPickerTarget.add)
                Text("縦リストを作成").tag(WidgetPickerTarget.newColumn)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.regular)
            Note(target == .newColumn ? "新しい縦リストの先頭に置く項目を選んでください。" : "空きに配置します。単独で置けない場合は、空きのある列の末尾に追加します。")
        case .append(let id):
            Heading("列\(studio.current.columnNumber(id))の末尾に追加")
            Note("列の幅と間隔に合わせて追加します。")
        case .replace:
            if let slot = replacement { Heading(slot.kind.title + "を入れ替え") }
            Note("横幅を保ち、上下の空きに合わせて高さを調整します。")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Button {
                studio.widgetPicker = nil
            } label: {
                Label("配置に戻る", systemImage: "chevron.left").frame(minHeight: 22)
            }.buttonStyle(.plain).foregroundStyle(Color.sea).keyboardShortcut(.cancelAction)
            heading
            TextField("ウィジェットを検索", text: $query).textFieldStyle(.roundedBorder).controlSize(.regular)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if results.isEmpty { Note("該当するウィジェットがありません。") }
                    ForEach(results) { kind in
                        Button {
                            guard studio.widgetPicker == target else { return }
                            if kind == replacement?.kind {
                                studio.widgetPicker = nil
                            } else {
                                studio.chooseWidget(kind, for: target)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: kind.symbol).frame(width: 20).foregroundStyle(Color.sea)
                                Text(kind.title)
                                Spacer()
                                if kind == replacement?.kind {
                                    Image(systemName: "checkmark").foregroundStyle(Color.sea)
                                }
                            }.padding(.horizontal, 10).frame(height: 32).background(
                                Color.white.opacity(kind == replacement?.kind ? 0.10 : 0.045),
                                in: RoundedRectangle(cornerRadius: 7)
                            ).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if let slot = replacement {
                        Divider().padding(.vertical, 4)
                        Button("高さを自動調整") { studio.replace(slot, with: slot.kind, reset: true) }.buttonStyle(
                            SoftButton())
                        Button("取り除く", role: .destructive) { studio.remove(slot) }.buttonStyle(SoftButton())
                    }
                }.padding(.bottom, 20)
            }.id(query)
        }
    }
}
