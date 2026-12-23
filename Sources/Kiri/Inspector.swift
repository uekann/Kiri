import ServiceManagement
import SwiftUI

struct Heading: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Text(name).font(.system(size: 14, weight: .semibold)) }
}
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(Color.quiet)
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(
                maxWidth: .infinity, alignment: .leading)
    }
}
struct FieldSlider: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var percent = true
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(percent ? "\(Int((value*100).rounded()))%" : "\(Int(value.rounded()))")
                    .foregroundStyle(Color.quiet).monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { proposed in
                        value = percent ? (proposed * 100).rounded() / 100 : proposed.rounded()
                    }), in: range
            ).controlSize(.small)
        }
    }
}
struct Inspector: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Pane.allCases, id: \.self) { pane in
                    let selected = pane == studio.pane
                    Button {
                        studio.pane = pane
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: pane.icon).font(.system(size: 16, weight: .medium)).frame(height: 20)
                            Text(pane.rawValue).font(.system(size: 11, weight: .medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(selected ? Color.sea : Color.quiet)
                            .background(
                                selected ? Color.sea.opacity(0.095) : .clear, in: RoundedRectangle(cornerRadius: 10)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch studio.pane {
                    case .layout:
                        if let id = studio.replacing, let slot = studio.current.slots.first(where: { $0.id == id }) {
                            ReplacementPicker(studio: studio, slot: slot)
                        } else {
                            LayoutPane(studio: studio)
                        }
                    case .wallpaper: WallpaperPane(studio: studio)
                    case .display: DisplayPane(studio: studio)
                    case .sources: SourcePane(studio: studio)
                    }
                }.padding(.horizontal, 19).padding(.top, 17).padding(.bottom, 25)
            }.id(studio.pane.rawValue + (studio.replacing?.uuidString ?? ""))
        }.font(.system(size: 12.5)).toggleStyle(.switch).controlSize(.small)
    }
}
struct LayoutPane: View {
    @ObservedObject var studio: Studio
    @State private var resetting = false
    var body: some View {
        HStack {
            if studio.editing || !studio.current.builtin {
                TextField("テンプレート名", text: $studio.current.name).font(.system(size: 14, weight: .semibold))
                    .controlSize(.regular)
            } else {
                Heading(studio.current.name)
            }
            Spacer()
            Button {
                studio.duplicate(blank: false)
            } label: {
                Image(systemName: "square.on.square")
            }
            .buttonStyle(.plain).help("テンプレートを複製します")
            Button {
                resetting = true
            } label: {
                Image(systemName: studio.current.builtin ? "arrow.counterclockwise" : "trash")
            }
            .buttonStyle(.plain).padding(.leading, 6).help(studio.current.builtin ? "初期設定に戻します" : "テンプレートを削除します")
        }.alert(studio.current.builtin ? "この配置を初期状態に戻しますか？" : "このテンプレートを削除しますか？", isPresented: $resetting) {
            Button("キャンセル", role: .cancel) {}
            Button(studio.current.builtin ? "初期状態に戻す" : "削除", role: .destructive) { studio.resetCurrent() }
        }
        FieldSlider(label: "外周の余白", value: $studio.current.margin, range: 0...0.20)
        if studio.editing { Note("枠を点線内にドラッグすると、表示された位置に入ります。列の外に出すと単独で配置できます。列の移動は上部の「列」マークをお使いください。") }
        VStack(spacing: 9) {
            HStack {
                Text("ウィジェット").foregroundStyle(Color.quiet)
                Spacer()
                Menu {
                    Menu("縦リストを作成") {
                        ForEach(Kind.allCases) { item in
                            Button(item.title) { studio.createColumn(item) }
                        }
                    }
                    Divider()
                    ForEach(Kind.allCases) { item in
                        Button {
                            studio.add(item)
                        } label: {
                            Label(item.title, systemImage: item.symbol)
                        }
                    }
                } label: {
                    Label("追加", systemImage: "plus").foregroundStyle(Color.sea)
                }.menuStyle(.borderlessButton).fixedSize()
            }
            if studio.current.slots.isEmpty { Note("「追加」から最初のウィジェットをお選びください。") }
            VStack(spacing: 1) {
                ForEach(studio.current.inspectorSlots) { slot in
                    HStack(spacing: 8) {
                        Button {
                            studio.selected = slot.id
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: slot.kind.symbol).font(.system(size: 13)).frame(width: 17)
                                    .foregroundStyle(studio.selected == slot.id ? Color.sea : Color.quiet)
                                Text(slot.kind.title).lineLimit(1)
                                Spacer(minLength: 0)
                                if let id = slot.columnID {
                                    Text("列\(studio.current.columnNumber(id))").font(
                                        .system(size: 10, weight: .semibold)
                                    )
                                    .foregroundStyle(Color.sea).padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Color.sea.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button {
                            studio.selected = slot.id
                            studio.replacing = slot.id
                        } label: {
                            Image(systemName: "arrow.left.arrow.right").frame(width: 20, height: 20).foregroundStyle(
                                Color.quiet)
                        }
                        .buttonStyle(.plain).help("列幅を保って入れ替えます").accessibilityLabel(slot.kind.title + "を入れ替え")
                        if studio.editing {
                            Button {
                                studio.remove(slot)
                            } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Color.quiet)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10).frame(height: 32).background(
                        studio.selected == slot.id ? Color.sea.opacity(0.12) : Color.white.opacity(0.041))
                }
            }.clipShape(RoundedRectangle(cornerRadius: 10))
            if let slot = studio.current.slots.first(where: { $0.id == studio.selected }),
                studio.editing || slot.columnID != nil
            {
                SizeControls(studio: studio, slot: slot)
            } else {
                Note("右端の矢印で列幅を保って入れ替えます。「追加」から縦リストを作成できます。")
            }
        }
        Divider()
        ThemeControls(theme: $studio.current.theme)
    }
}

struct WallpaperPane: View {
    @ObservedObject var studio: Studio
    var body: some View {
        Heading("壁紙ライブラリ")
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(Storage.choices + studio.library.photos, id: \.self) { key in
                Button {
                    studio.chooseWallpaper(key)
                } label: {
                    VStack(spacing: 6) {
                        PhotoTile(key: key).frame(height: 56).clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9).inset(by: -1.5).stroke(
                                    studio.current.wallpaper == key ? Color.sea : .clear, lineWidth: 1.5))
                        Text(Storage.title(key)).font(.system(size: 10.5)).lineLimit(1)
                            .foregroundStyle(studio.current.wallpaper == key ? Color.sea : Color.quiet)
                    }
                }.buttonStyle(.plain)
            }
        }
        Button {
            studio.pickPhoto()
        } label: {
            Label(studio.library.autoImport ? "画像を選んで壁紙に設定…" : "画像を読み込む…", systemImage: "photo.badge.plus")
                .frame(maxWidth: .infinity)
        }.buttonStyle(SoftButton())
        Toggle("読み込み時に壁紙へ自動適用", isOn: $studio.library.autoImport)
        Note(
            studio.library.autoImport
                ? "画像をドロップしても、以下の加工を反映してすぐに壁紙へ設定します。ウィジェットの公開状態は変わりません。" : "画像をここにドロップして、適用前に加工を確認できます。")
        Divider()
        Heading("画面に合わせた加工")
        FieldSlider(label: "ぼかし", value: $studio.current.effects.blur, range: 0...60, percent: false)
        Picker("補正方法", selection: $studio.current.effects.physical) {
            Text("画面の比率").tag(false)
            Text("画面の実寸").tag(true)
        }.pickerStyle(.segmented)
        Note(
            studio.current.effects.physical
                ? "ディスプレイの実寸と解像度から、ぼかしの幅をミリ単位でそろえます。寸法が不明な場合は比率で補正します。" : "画面の短辺に対するぼかしの割合をそろえます。")
        FieldSlider(label: "暗さ", value: $studio.current.effects.dim, range: 0...0.8)
        FieldSlider(label: "角の丸み（pt）", value: $studio.current.effects.corners, range: 0...60, percent: false)
        Toggle("メニューバーの背景を黒くする", isOn: $studio.current.effects.blackBar)
        Note("この画面では上端 \(Int(studio.display.bar)) pt を検出しています。")
    }
}
struct DisplayPane: View {
    @ObservedObject var studio: Studio
    @State private var launch = SMAppService.mainApp.status == .enabled
    var body: some View {
        Heading("デスクトップに表示")
        Toggle("ウィジェット", isOn: $studio.library.draft.widgets)
        Toggle("壁紙も変更する", isOn: $studio.library.draft.wallpaper)
        if studio.library.draft.wallpaper {
            Toggle("全画面で壁紙を統一", isOn: $studio.library.draft.unifiesWallpaper)
        }
        Picker(studio.library.draft.widgets ? "ウィジェットの表示先" : "壁紙の表示先", selection: $studio.library.draft.target) {
            ForEach(Output.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
        }.controlSize(.regular).disabled(!studio.library.draft.widgets && studio.library.draft.unifiesWallpaper)
        if studio.library.draft.unifiesWallpaper && studio.library.draft.wallpaper {
            Note("メイン画面の壁紙と加工をすべての画面に使います。ぼかしと黒帯は画面ごとに補正します。")
        } else if studio.library.draft.wallpaper {
            Note("壁紙の変更も同じ表示先に適用します。")
        }
        Button {
            var project = studio.library.draft
            project.widgets = true
            project.wallpaper = true
            project.target = .main
            project.unifiesWallpaper = true
            studio.library.draft = project
        } label: {
            Label("メインに表示・ほかは壁紙のみ", systemImage: "display.2").frame(maxWidth: .infinity)
        }.buttonStyle(SoftButton())
        ForEach(studio.displays) { d in
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: d.builtin ? "laptopcomputer" : "display")
                    Text(d.builtin ? "内蔵ディスプレイ" : d.name).lineLimit(1).fontWeight(.medium)
                    Spacer()
                    if studio.library.draft.target == .custom {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { studio.library.draft.chosen.contains(d.id) },
                                set: { enabled in
                                    if enabled {
                                        studio.library.draft.chosen.insert(d.id)
                                    } else {
                                        studio.library.draft.chosen.remove(d.id)
                                    }
                                })
                        ).labelsHidden()
                    } else if studio.library.draft.includes(d) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sea)
                    }
                }
                Text("\(d.width) × \(d.height) px   ·   バー \(Int(d.bar)) pt").font(.system(size: 11)).foregroundStyle(
                    Color.quiet)
                Text(
                    studio.library.draft.showsWidgets(d)
                        ? (studio.library.draft.showsWallpaper(d) ? "ウィジェットと壁紙" : "ウィジェットのみ")
                        : (studio.library.draft.showsWallpaper(d) ? "壁紙のみ" : "対象外")
                )
                .foregroundStyle(Color.sea).font(.caption)
                Picker(
                    "配置",
                    selection: Binding(
                        get: { studio.library.draft.separate[d.id] ?? "" },
                        set: { value in
                            studio.library.draft.separate[d.id] = value.isEmpty ? nil : value
                        })
                ) {
                    Text("選択中に合わせる").tag("")
                    ForEach(studio.library.draft.layouts) { layout in Text(layout.name).tag(layout.id) }
                }.disabled(!studio.library.draft.includes(d))
            }.padding(12).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
        }
        Toggle("外部画面で個人情報を隠す", isOn: $studio.library.draft.hidePrivate)
        Note("予定・メール・チャット・AI のセッション名を非表示にします。ミラーリングは対象外です。")
        Divider()
        Heading("電力と起動")
        Picker("", selection: $studio.library.sources.energy) {
            ForEach(Energy.allCases, id: \.self) { energy in Text(energy.rawValue).tag(energy) }
        }.labelsHidden().pickerStyle(.segmented)
        Note("自動ではバッテリー駆動時に省電力へ切り替えます。低電力モード時は常に省電力です。ほかのウインドウで隠れている間は定期更新を停止します。")
        Toggle(
            "ログイン時に起動",
            isOn: Binding(
                get: { launch },
                set: { should in
                    do {
                        if should {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                        launch = SMAppService.mainApp.status == .enabled
                        if SMAppService.mainApp.status == .requiresApproval {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } catch { studio.error = error.localizedDescription }
                }))
        Button("最新のデータを取得") { studio.refreshVisible(force: true) }.buttonStyle(SoftButton())
        Divider()
        UpdateSettings()
    }
}
struct SourcePane: View {
    @ObservedObject var studio: Studio
    @State private var city = ""
    @State private var places = [Place]()
    @State private var notice = ""
    var body: some View {
        Group {
            GoogleCalendarForm(studio: studio)
            Divider()
            GmailForm(studio: studio)
            Divider()
            Heading("ミュージック")
            if Playback.executable != nil {
                Toggle(
                    "システムの再生情報を表示",
                    isOn: Binding(
                        get: { studio.library.sources.useSystemMedia != false },
                        set: { studio.library.sources.useSystemMedia = $0 }))
                Note("「再生中」にはブラウザなどが Mac に通知した曲名や動画のタイトルも表示します。")
            }
            Toggle("プレーヤーとの連携と操作", isOn: $studio.library.sources.playerAccess)
            Note("Spotify と Apple Music の曲変更通知に対応します。オンにすると起動中のプレーヤーからも取得し、デスクトップから操作できます。")
            Divider()
        }
        Group {
            Heading("天気  ·  " + studio.library.sources.city)
            Toggle("天気予報を取得", isOn: $studio.library.sources.forecast)
            HStack {
                TextField("都市名", text: $city).textFieldStyle(.roundedBorder).onSubmit(search)
                Button("検索", action: search).disabled(city.isEmpty)
            }.controlSize(.regular)
            if !notice.isEmpty { Note(notice) }
            ForEach(places) { place in
                Button(place.description) {
                    var options = studio.library.sources
                    options.city = place.name
                    options.latitude = place.latitude
                    options.longitude = place.longitude
                    studio.library.sources = options
                    places = []
                    city = ""
                }.buttonStyle(.link)
            }
            Link("Weather data by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
            Divider()
            ChannelForm(studio: studio, kind: .slack)
            Divider()
            ChannelForm(studio: studio, kind: .discord)
            Divider()
            Heading("Codex")
            Note("この Mac の ~/.codex にあるセッション一覧と直近の利用記録を参照します。残量は記録時点の値です。")
            Divider()
            AssistantForm(studio: studio)
        }
    }
    func search() {
        notice = "検索中…"
        Task { @MainActor in
            do {
                places = try await API.shared.find(city)
                notice = places.isEmpty ? "都市名をローマ字でもお試しください。" : ""
            } catch { notice = "都市名を検索できませんでした。" }
        }
    }
}
struct ChannelForm: View {
    @ObservedObject var studio: Studio
    let kind: Kind
    @State private var input = ""
    @State private var token = ""
    @State private var notice = ""
    var saved: String { kind == .slack ? studio.library.sources.slack : studio.library.sources.discord }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Heading(kind.title)
            Picker(
                "取得方法",
                selection: Binding(
                    get: { studio.library.sources.mode(kind) },
                    set: { value in
                        studio.library.sources.setMode(value, for: kind)
                        token = ""
                        notice = ""
                    })
            ) {
                ForEach(ChannelMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if studio.library.sources.mode(kind) == .local {
                NoticeAccess(studio: studio, monitor: studio.hub.local, kind: kind)
            } else if studio.library.sources.mode(kind) == .api {
                Note(
                    kind == .slack
                        ? "履歴を読む権限があるユーザー OAuth トークン（xoxp）または Bot トークン（xoxb）を指定してください。"
                        : "閲覧権限とメッセージ履歴の権限がある Bot を指定してください。本文には Message Content Intent が必要です。")
                TextField("チャンネル ID", text: $input)
                SecureField(
                    saved.isEmpty ? (kind == .slack ? "Slack OAuth トークン" : "Bot トークン") : "保存済み・空欄で変更なし", text: $token)
                HStack {
                    Button("接続を確認して保存") { connect() }
                    if !saved.isEmpty {
                        Button("解除") {
                            do {
                                try Secrets.save("", for: kind)
                                if kind == .slack {
                                    studio.library.sources.slack = ""
                                } else {
                                    studio.library.sources.discord = ""
                                }
                                input = ""
                                token = ""
                                notice = ""
                            } catch { studio.error = error.localizedDescription }
                        }
                    }
                }
                Note(notice.isEmpty ? "トークンはキーチェーンに保存します。" : notice)
            } else {
                Note("このサービスの取得を停止しています。")
            }
        }.controlSize(.regular).textFieldStyle(.roundedBorder).onAppear { input = saved }
    }
    func connect() {
        let channel = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard API.valid(channel, for: kind), !key.isEmpty || !saved.isEmpty,
            !key.contains(where: \.isWhitespace)
        else {
            notice = "ID とトークンをご確認ください。"
            return
        }
        notice = "接続中…"
        Task { @MainActor in
            do {
                _ = try await API.shared.messages(kind, channel: channel, override: key.isEmpty ? nil : key)
                if !key.isEmpty { try Secrets.save(key, for: kind) }
                token = ""
                if kind == .slack {
                    studio.library.sources.slack = channel
                } else {
                    studio.library.sources.discord = channel
                }
                notice = "保存しました。"
                studio.refreshVisible(force: true)
            } catch { notice = error.localizedDescription }
        }
    }
}

struct GoogleCalendarForm: View {
    @ObservedObject var studio: Studio
    @State private var input = ""
    @State private var name = ""
    @State private var notice = ""
    @State private var working = false
    var sources: [CalendarSource] { studio.library.sources.googleCalendars ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Google カレンダー")
            Note("「直近の予定」に、Google から直接取得した2週間分の予定を表示します。複数のカレンダーを追加できます。")
            ForEach(sources) { source in
                HStack {
                    Toggle(
                        source.name,
                        isOn: Binding(
                            get: { source.enabled },
                            set: { enabled in
                                var list = sources
                                if let index = list.firstIndex(where: { $0.id == source.id }) {
                                    list[index].enabled = enabled
                                    studio.library.sources.googleCalendars = list
                                }
                            }))
                    Spacer()
                    Button("解除") { remove(source) }.disabled(working)
                }
            }
            Link(
                "Google カレンダーの設定を開く", destination: URL(string: "https://calendar.google.com/calendar/u/0/r/settings")!
            )
            Note("対象のカレンダーで「カレンダーの統合」を開き、iCal 形式の非公開 URL をコピーしてください。URL はキーチェーンに保存します。")
            SecureField("iCal 形式の非公開 URL または公開 URL", text: $input)
            TextField("表示名（任意）", text: $name)
            HStack {
                Button("接続して追加") { add() }.disabled(working || input.isEmpty)
                if working { ProgressView().controlSize(.small) }
            }
            if !notice.isEmpty { Note(notice) }
        }.textFieldStyle(.roundedBorder).controlSize(.regular)
    }
    private func add() {
        working = true
        notice = ""
        Task { @MainActor in
            defer { working = false }
            do {
                let source = try await studio.hub.calendar.connect(input, name: name, existing: sources)
                studio.library.sources.googleCalendars = sources + [source]
                input = ""
                name = ""
                notice = "追加しました。枠に「直近の予定」を選ぶと表示されます。"
            } catch { notice = (error as? KiriError)?.errorDescription ?? "接続できませんでした。" }
        }
    }
    private func remove(_ source: CalendarSource) {
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                try await studio.hub.calendar.remove(source)
                studio.library.sources.googleCalendars = sources.filter { $0.id != source.id }
                notice = ""
            } catch { notice = "キーチェーンから削除できませんでした。" }
        }
    }
}
struct AssistantForm: View {
    @ObservedObject var studio: Studio
    @State private var installed = ClaudeStatus().installed
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Claude")
            Note("Claude Code とデスクトップ版の Code セッション、直近の利用記録を読み取ります。残量の記録がない場合は、次の連携をお使いください。")
            Note("連携すると ~/.claude/settings.json の statusLine に Kiri を追加します。元の表示を保ち、利用率と更新日時を保存します。解除すると元のコマンドに戻ります。")
            Button(installed ? "Claude Code 連携を解除" : "Claude Code の残量表示を有効化") {
                do {
                    try ClaudeStatus().configure(enable: !installed)
                    installed = ClaudeStatus().installed
                    studio.hub.refreshClaude()
                } catch { studio.error = error.localizedDescription }
            }
            if installed { Note("Claude Code の次の利用時に残量が提供されると反映されます。Kiri の移動や削除の前に解除してください。") }
            Divider()
            Heading("Antigravity")
            Note("アプリと CLI のセッション一覧を読み取ります。残量の表示にはログイン済みの公式 CLI（agy）が必要です。省電力時は30分ごとに確認します。")
        }
    }
}
struct NoticeAccess: View {
    @ObservedObject var studio: Studio
    @ObservedObject var monitor: LocalMessages
    let kind: Kind
    @State private var trusted = LocalMessages.trusted
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Note("Bot は不要です。Mac に届く新しい通知と Dock のバッジを表示します。過去の投稿は取得しません。")
            if trusted {
                Label("この Kiri はアクセシビリティ許可済みです", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Color.sea)
                if monitor.targets.contains(kind) {
                    Note(
                        monitor.state == .limited
                            ? "通知センターへの接続を再試行しています。Dock のバッジは定期的に確認します。"
                            : "通知を待っています。\(kind.title) のバナーと通知プレビューをオンにしてください。")
                }
            } else {
                Label("この Kiri では許可を確認できません", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                Note("「アクセシビリティ」で Kiri を許可してください。すでにオンの場合は、古い Kiri を一覧から外し、次のアプリを追加し直してください。")
                Text(Bundle.main.bundleURL.path).font(.caption.monospaced()).textSelection(.enabled)
                    .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                Button("この Kiri を Finder で表示") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }.buttonStyle(.link)
                Button("アクセシビリティ設定を開く") { LocalMessages.requestPermission() }
            }
            HStack {
                Button("許可を再確認") {
                    recheck()
                    checked = true
                }
                if checked { Text(trusted ? "許可済み" : "未許可").font(.caption).foregroundStyle(Color.quiet) }
            }
            if !studio.current.slots.contains(where: { $0.kind == kind }) {
                Note("現在のテンプレートに \(kind.title) はありません。「配置」でウィジェットを追加してください。")
                Button("\(kind.title) をプレビューに追加") { studio.add(kind) }.buttonStyle(.link)
            } else if studio.library.draft.hidePrivate && !studio.display.builtin {
                Note("外部画面の非表示設定が有効です。内蔵画面のプレビューで確認できます。")
            }
        }
        .onAppear { trusted = LocalMessages.trusted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
    }

    private func recheck() {
        trusted = LocalMessages.trusted
        studio.refreshVisible()
        studio.hub.recheckNotifications()
    }
}

struct WidgetReplacementMenu: View {
    @ObservedObject var studio: Studio
    let slot: Slot
    var body: some View {
        ForEach(Kind.allCases) { item in
            Button {
                studio.replace(slot, with: item)
            } label: {
                Label(item.title, systemImage: item.symbol)
            }
        }
        Divider()
        ColumnMenu(studio: studio, slot: slot)
        Button("高さを自動調整") { studio.replace(slot, with: slot.kind, reset: true) }
        Button("取り除く", role: .destructive) { studio.remove(slot) }
    }
}
