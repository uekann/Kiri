import SwiftUI

struct ThemeControls: View {
    @Binding var theme: Theme
    private let colors = [0xFFFFFF, 0x000000, 0x191B31, 0xFFF0D5, 0x96E5CE, 0xA1C3FF, 0xFFACBA]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading("スタイル")
            Palette(title: "文字色", value: $theme.foreground, colors: colors)
            Palette(
                title: "強調色", value: $theme.accent,
                colors: [0xFFD052, 0x80EADB, 0xFF9B79, 0xFF9CCF, 0xB9B7FF, 0x72BDFF, 0x5040A8])
            Palette(
                title: "背景色",
                value: Binding(
                    get: { theme.background },
                    set: {
                        theme.panelRGB = $0
                        if theme.panels == 0 { theme.panels = 0.25 }
                    }), colors: colors)
            FieldSlider(
                label: "背景の不透明度",
                value: Binding(
                    get: { theme.panels },
                    set: {
                        theme.panelRGB = theme.background
                        theme.panels = $0
                    }))
            Palette(
                title: "枠の色",
                value: Binding(
                    get: { theme.outline },
                    set: {
                        theme.borderRGB = $0
                        if (theme.borderOpacity ?? 0) == 0 { theme.borderOpacity = 0.6 }
                    }), colors: colors)
            FieldSlider(
                label: "枠の不透明度",
                value: Binding(
                    get: { theme.borderOpacity ?? 0 },
                    set: { theme.borderOpacity = $0 }))
            if (theme.borderOpacity ?? 0) > 0 {
                FieldSlider(
                    label: "枠の太さ",
                    value: Binding(
                        get: { theme.borderWidth ?? 1 },
                        set: { theme.borderWidth = $0 }), range: 1...5, percent: false)
            } else if theme.borderOpacity == nil && theme.panels == 0 {
                Button("再生中の標準枠も非表示にする") { theme.borderOpacity = 0 }.buttonStyle(.link)
            }
            Picker("背景と枠の形", selection: Binding(get: { theme.hasRoundCorners }, set: { theme.rounded = $0 })) {
                Text("直角").tag(false)
                Text("角丸").tag(true)
            }.pickerStyle(.segmented)
            Toggle("細字の時計", isOn: $theme.thinClock)
            Toggle("日付と曜日を日本語で表示", isOn: $theme.japanese)
        }
    }
}

private struct Palette: View {
    let title: String
    @Binding var value: Int
    let colors: [Int]
    private var color: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(rgb: value)) },
            set: { new in
                guard let rgb = NSColor(new).usingColorSpace(.sRGB) else { return }
                func byte(_ c: CGFloat) -> Int { Int((max(0, min(1, c)) * 255).rounded()) }
                value = (byte(rgb.redComponent) << 16) | (byte(rgb.greenComponent) << 8) | byte(rgb.blueComponent)
            })
    }
    var body: some View {
        HStack(spacing: 7) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            ForEach(colors, id: \.self) { rgb in
                Button {
                    value = rgb
                } label: {
                    Circle().fill(Color(nsColor: NSColor(rgb: rgb))).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(.white.opacity(0.28)))
                        .overlay(
                            Circle().inset(by: -2).stroke(value == rgb ? Color.sea : Color.clear, lineWidth: 1.5))
                }.buttonStyle(.plain).help(label(rgb)).accessibilityLabel(title + " " + label(rgb))
            }
            ColorPicker(title, selection: color, supportsOpacity: false).labelsHidden().frame(width: 32)
        }
    }
    private func label(_ color: Int) -> String {
        let name = [
            0: "黒", 0xFFFFFF: "白", 0x191B31: "濃紺", 0xFFF0D5: "クリーム", 0x96E5CE: "ミント",
            0xA1C3FF: "水色", 0xFFACBA: "ピンク",
        ][color]
        return (name.map { $0 + " " } ?? "") + String(format: "#%06X", color)
    }
}
