import SwiftUI

extension Studio {
    func createColumn(_ kind: Kind) {
        var layout = current
        guard let id = layout.createColumn(startingWith: kind) else {
            error = "縦リストを置ける空きがありません。空のテンプレートでも作成できます。"
            return
        }
        current = layout
        selected = id
        editing = true
    }

    func add(_ kind: Kind, to list: WidgetColumn) {
        var layout = current
        guard let id = layout.append(kind, to: list.id) else {
            error = "リストの高さの上限を超えます。上限を増やすか、間隔を狭くしてください。"
            return
        }
        current = layout
        selected = id
    }
}

/// In-window selection stays open while the editor changes activation or its live preview refreshes.
struct ReplacementPicker: View {
    @ObservedObject var studio: Studio
    let slot: Slot
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Button {
                studio.replacing = nil
            } label: {
                Label("配置に戻る", systemImage: "chevron.left")
            }.buttonStyle(.plain).foregroundStyle(Color.sea).keyboardShortcut(.cancelAction)
            Heading(slot.kind.title + "を入れ替え")
            Note("横幅を保ち、上下の空きに合わせて高さを調整します。")
            TextField("ウィジェットを検索", text: $query).textFieldStyle(.roundedBorder).controlSize(.regular)
            ForEach(Kind.allCases.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) {
                kind in
                Button {
                    if kind == slot.kind { studio.replacing = nil } else { studio.replace(slot, with: kind) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: kind.symbol).frame(width: 20).foregroundStyle(Color.sea)
                        Text(kind.title)
                        Spacer()
                        if kind == slot.kind { Image(systemName: "checkmark").foregroundStyle(Color.sea) }
                    }.padding(.horizontal, 10).frame(height: 30).background(
                        Color.white.opacity(kind == slot.kind ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: 7)
                    ).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()
            Button("高さを自動調整") { studio.replace(slot, with: slot.kind, reset: true) }.buttonStyle(SoftButton())
            Button("取り除く", role: .destructive) { studio.remove(slot) }.buttonStyle(SoftButton())
        }
    }
}

struct SizeControls: View {
    @ObservedObject var studio: Studio
    let slot: Slot
    private var column: WidgetColumn? { studio.current.column(slot.columnID) }
    private var levels: [String] { ["小", "中", "大"] }

    func configure(_ change: (inout WidgetColumn) -> Void) {
        guard var list = column else { return }
        change(&list)
        if !studio.current.configure(list) { studio.error = "上限を超えるか、ほかの枠と重なります。位置や間隔をご確認ください。" }
    }
    func resize(_ width: Int?, _ height: Int) {
        if !studio.current.resize(slot.id, width: width, height: height) {
            studio.error = "このサイズではほかの枠と重なるか、リストの上限を超えます。"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ColumnMenu(studio: studio, slot: slot)
            if let list = column {
                HStack {
                    Heading("縦リスト\(studio.current.columnNumber(list.id))")
                    Spacer()
                    Menu("末尾に追加") {
                        ForEach(Kind.allCases) { kind in
                            Button(kind.title) { studio.add(kind, to: list) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(Color.sea)
                }
                Picker(
                    "列の幅", selection: Binding(get: { list.widthTier }, set: { n in configure { $0.widthTier = n } })
                ) {
                    if list.isTemplate { Text("元の幅").tag(0) }
                    ForEach(1...3, id: \.self) { n in Text(levels[n - 1]).tag(n) }
                }.pickerStyle(.segmented)
                Picker(
                    "この枠の高さ",
                    selection: Binding(
                        get: { slot.heightTier ?? (list.isTemplate ? 0 : slot.kind.defaultHeightTier) },
                        set: { height in
                            if height == 0 {
                                studio.replace(slot, with: slot.kind, reset: true)
                            } else {
                                resize(nil, height)
                            }
                        })
                ) {
                    if list.isTemplate { Text("自動").tag(0) }
                    ForEach(1...3, id: \.self) { n in Text("\(n)").tag(n) }
                }.pickerStyle(.segmented)
                Stepper(
                    "間隔   \(list.gap.formatted())",
                    value: Binding(
                        get: { list.gap }, set: { n in configure { $0.gap = n } }), in: 0...3, step: 0.25)
                Stepper(
                    "高さの上限   \(list.capacity)",
                    value: Binding(
                        get: { list.capacity }, set: { n in configure { $0.capacity = n } }), in: 1...13)
                Note("高さ1は配置領域の7.5%です。枠をドラッグして並べ替えたり、ほかの列に移動したりできます。")
                Button("位置を保ってリストを解除") { studio.current.ungroup(list.id) }.buttonStyle(SoftButton())
            } else {
                Text(slot.kind.title + "のサイズ").fontWeight(.semibold)
                Grid(horizontalSpacing: 7, verticalSpacing: 5) {
                    GridRow {
                        Text("高さ").foregroundStyle(Color.quiet)
                        ForEach(1...3, id: \.self) { w in Text("幅" + levels[w - 1]).foregroundStyle(Color.quiet) }
                    }
                    ForEach(1...3, id: \.self) { h in
                        GridRow {
                            Text(levels[h - 1])
                            ForEach(1...3, id: \.self) { w in
                                Button {
                                    resize(w, h)
                                } label: {
                                    let selected =
                                        abs(slot.rect.width - WidgetGrid.width(w)) < 0.001
                                        && abs(slot.rect.height - WidgetGrid.height(h)) < 0.001
                                    RoundedRectangle(cornerRadius: 2).fill(Color.sea.opacity(selected ? 1 : 0.55))
                                        .frame(width: CGFloat(w + 1) * 8, height: CGFloat(h) * 5)
                                        .frame(width: 57, height: 24)
                                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                                }.buttonStyle(.plain).accessibilityLabel("幅\(levels[w-1])、高さ\(levels[h-1])")
                            }
                        }
                    }
                }
            }
        }.padding(.vertical, 5)
    }
}

struct ColumnMenu: View {
    @ObservedObject var studio: Studio
    let slot: Slot
    var body: some View {
        if let columns = studio.current.columns, !columns.isEmpty {
            Menu("縦リストへ移動") {
                ForEach(columns) { list in
                    Menu("列\(studio.current.columnNumber(list.id))") {
                        let others = studio.current.members(of: list.id, excluding: slot.id)
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, item in
                            Button("「\(item.kind.title)」の前") { move(list, index) }
                        }
                        Button("末尾") { move(list, others.count) }
                    }
                }
            }
        }
    }
    private func move(_ list: WidgetColumn, _ index: Int) {
        var layout = studio.current
        guard layout.insert(slot.id, into: list.id, at: index) else {
            studio.error = "縦リストの高さの上限を超えます。上限や間隔を調整してください。"
            return
        }
        studio.current = layout
        studio.selected = slot.id
        studio.status = ""
    }
}
