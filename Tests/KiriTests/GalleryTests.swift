import AppKit
import XCTest

@testable import Kiri

final class GalleryTests: XCTestCase {
    private func sample() -> Snapshot {
        var s = Snapshot()
        s.now = Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 12, day: 23, hour: 19, minute: 56))!
        s.power = Power(level: Gauge(0.76, "バッテリー"), onBattery: true)
        s.gauges = [.cpu: Gauge(0.23), .memory: Gauge(0.52, "16.6 / 32 GB"), .disk: Gauge(0.72, "720 / 995 GB")]
        s.speed = Throughput(down: 3.45e6, up: 0.23e6)
        s.weather = Forecast(
            city: "つくば",
            days: [1, 2, 3, 63, 1, 0, 0].enumerated().map { i, code in
                Forecast.Day(
                    date: s.now.addingTimeInterval(Double(i) * 86400), code: code,
                    temperature: [7, 12, 9, 8, 10, 13, 11][i])
            })
        s.tracks[.spotify] = Track(source: .spotify, title: "Midnight Garden", artist: "Kiri Radio", playing: true)
        s.codex = CodexSnapshot(
            items: [
                Entry(title: "壁紙のプレビューを追加", date: s.now.addingTimeInterval(-460)),
                Entry(title: "外部画面のレイアウト調整", date: s.now.addingTimeInterval(-2500)),
                Entry(title: "バッテリー使用量の確認", date: s.now.addingTimeInterval(-8600)),
                Entry(title: "ダークテーマの配色", date: s.now.addingTimeInterval(-9900)),
            ],
            quotas: [
                Quota(remaining: Gauge(0.84), window: 300, reset: s.now.addingTimeInterval(7200)),
                Quota(remaining: Gauge(0.63), window: 10080, reset: s.now.addingTimeInterval(432000)),
            ], observed: s.now)
        s.entries[.agenda] = [
            Entry(title: "読書の時間", date: s.now.addingTimeInterval(2040)),
            Entry(title: "チームミーティング", date: s.now.addingTimeInterval(46800)),
            Entry(title: "デザインレビュー", date: s.now.addingTimeInterval(63000)),
        ]
        s.entries[.mail] = [
            Entry(title: "来週のスケジュール", detail: "Studio", date: s.now.addingTimeInterval(-3600)),
            Entry(title: "デザイン資料の共有", detail: "Design Team", date: s.now.addingTimeInterval(-8400)),
            Entry(title: "年末のご案内", detail: "Cafe", date: s.now.addingTimeInterval(-9600)),
        ]
        s.entries[.claudeSessions] = [
            Entry(title: "週報の下書き", date: s.now.addingTimeInterval(-320)),
            Entry(title: "次の企画を整理", date: s.now.addingTimeInterval(-5400)),
            Entry(title: "メモの分類", date: s.now.addingTimeInterval(-6500)),
        ]
        s.entries[.gravitySessions] = [
            Entry(title: "カレンダーを接続", date: s.now.addingTimeInterval(-980)),
            Entry(title: "通知表示をテスト", date: s.now.addingTimeInterval(-7300)),
            Entry(title: "ギャラリーを更新", date: s.now.addingTimeInterval(-8900)),
        ]
        func allowance(_ label: String, _ value: Double, _ hours: Double) -> Allowance {
            Allowance(name: label, fraction: value, reset: s.now.addingTimeInterval(hours * 3600), observed: s.now)
        }
        s.allowances[.claudeLimits] = [allowance("5時間", 0.67, 3.5), allowance("週間", 0.92, 73)]
        s.allowances[.gravityLimits] = [
            allowance("Gemini 5h", 0.86, 2.2), allowance("Gemini 週間", 0.56, 132),
            allowance("Claude/GPT 5h", 0.38, 2.2), allowance("Claude/GPT 週間", 0.79, 132),
        ]
        return s
    }
    /// Use the production renderer with fixed illustrative data. No account or desktop access.
    @MainActor func testGallery() throws {
        let target = ProcessInfo.processInfo.environment["KIRI_EXPORT_GALLERY"]
        let scale = target == nil ? 0.24 : 1.0
        let w = 2176
        let h = 2340
        let cg = try XCTUnwrap(
            CGContext(
                data: nil, width: Int(Double(w) * scale), height: Int(Double(h) * scale),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let display = Display(
            id: "gallery", name: "", frame: CGRect(x: 0, y: 0, width: 1710, height: 1107), scale: 1,
            millimeters: .zero, bar: 34, builtin: true, main: true)
        let old = NSGraphicsContext.current
        defer { NSGraphicsContext.current = old }
        let data = sample()
        cg.translateBy(x: 0, y: Double(cg.height))
        cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        let p = Painter(Double(w), Double(h), Theme(), data)
        p.fill(CGRect(x: 0, y: 0, width: w, height: h), NSColor(rgb: 0x17181B))
        p.icon("sun.haze.fill", 100, 71, 72, NSColor(rgb: 0x93E4CB))
        p.text("Kiri", 158, 71, 130, 59, .bold, nil, align: .left)
        p.text("テンプレートと壁紙", 309, 75, 800, 35, .medium, nil, align: .left)
        p.text("表示データはサンプルです", 1250, 74, 860, 26, .medium, p.muted, align: .right)
        let layouts = Layout.presets
        for (i, layout) in layouts.enumerated() {
            let x = 64.0 + Double(i % 2) * 1042
            let y = 164.0 + Double(i / 2) * 724
            let fw = 1006.0
            let fh = 651.0
            p.text(layout.name, x, y, 690, 34, .semibold, nil, align: .left)
            p.text("壁紙   " + Storage.title(layout.wallpaper), x + 700, y, 306, 25, .medium, p.muted, align: .right)
            let image = try Renderer.render(layout, on: display, maxWidth: Int(fw * scale))
            cg.saveGState()
            cg.translateBy(x: x, y: y + 35)
            cg.addPath(
                CGPath(
                    roundedRect: CGRect(x: 0, y: 0, width: fw, height: fh), cornerWidth: 15, cornerHeight: 15,
                    transform: nil))
            cg.clip()
            cg.saveGState()
            cg.translateBy(x: 0, y: fh)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(image, in: CGRect(x: 0, y: 0, width: fw, height: fh))
            cg.restoreGState()
            cg.scaleBy(x: fw / display.frame.width, y: fh / display.frame.height)
            for slot in layout.slots {
                let frame = slot.frame(in: layout.contentArea(display.area))
                cg.saveGState()
                cg.translateBy(x: frame.minX, y: frame.minY)
                cg.clip(to: CGRect(origin: .zero, size: frame.size))
                Painter(frame.width, frame.height, layout.theme, data).paint(slot.kind, controls: true)
                cg.restoreGState()
            }
            cg.restoreGState()
        }
        let image = try XCTUnwrap(cg.makeImage())
        if let target {
            let data = try XCTUnwrap(
                NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.94]))
            try data.write(to: URL(fileURLWithPath: target))
        }
    }
}
