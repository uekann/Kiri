import AppKit
import CoreImage
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Layout coordinates start at the top left of the usable screen.
struct Display: Equatable, Identifiable {
    var id: String
    var name: String
    var frame: CGRect
    var scale: Double
    var millimeters: CGSize
    var bar: Double
    var builtin: Bool
    var main: Bool
    var ratio: Double { frame.width / frame.height }
    var width: Int { Int((frame.width * scale).rounded()) }
    var height: Int { Int((frame.height * scale).rounded()) }
    var area: CGRect {
        let free = frame.height - bar
        let w = min(frame.width, free * 2.1)
        let h = min(free, frame.width / 1.15)
        return CGRect(x: (frame.width - w) / 2, y: bar + (free - h) / 2, width: w, height: h)
    }
    static func id(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    static func uuid(_ id: CGDirectDisplayID) -> String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return String(id)
    }
    var screen: NSScreen? { NSScreen.screens.first { Self.uuid(Self.id(for: $0)) == id } }
    static func measure(barFrames: [CGRect], bounds: CGRect, safeTop: Double, visibleTop: Double) -> Double {
        let menu = barFrames.first { candidate in
            abs(candidate.minX - bounds.minX) < 1 && abs(candidate.minY - bounds.minY) < 1
                && abs(candidate.width - bounds.width) < 2 && (15...90).contains(candidate.height)
        }
        return max(ceil(safeTop), menu?.height ?? ((15...90).contains(visibleTop) ? visibleTop : 0))
    }
    static func connected() -> [Display] {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
        let bars: [CGRect] = windows.compactMap {
            guard $0[kCGWindowLayer as String] as? Int32 == CGWindowLevelForKey(.mainMenuWindow),
                let bounds = $0[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        return NSScreen.screens.map { screen in
            let number = id(for: screen)
            let bar = measure(
                barFrames: bars, bounds: CGDisplayBounds(number), safeTop: screen.safeAreaInsets.top,
                visibleTop: screen.frame.maxY - screen.visibleFrame.maxY)
            return Display(
                id: uuid(number), name: screen.localizedName, frame: screen.frame,
                scale: screen.backingScaleFactor, millimeters: CGDisplayScreenSize(number), bar: bar,
                builtin: CGDisplayIsBuiltin(number) != 0, main: number == CGMainDisplayID())
        }
    }
    /// Slider units are points on a 1710 × 1107 pt, 326.6 × 211.4 mm reference panel.
    func radius(_ effects: Effects) -> Double {
        let pixels = min(Double(height), Double(width))
        let physical = min(millimeters.height, millimeters.width)
        if effects.physical && (90...1600).contains(physical) {
            return effects.blur * pixels / physical * (211.4 / 1107)
        }
        return effects.blur * pixels / 1107
    }
}

enum Storage {
    static let root: URL = {
        if let dir = ProcessInfo.processInfo.environment["KIRI_HOME"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kiri")
    }()
    static let settings = root.appendingPathComponent("Settings.json")
    static let photos = root.appendingPathComponent("Photos")
    static let output = root.appendingPathComponent("Rendered")
    static let choices = ["grove", "tide", "summit", "eclipse", "mist", "silk"]
    static let names = ["grove": "若葉", "tide": "白波", "summit": "稜線", "eclipse": "月蝕", "mist": "淡雪", "silk": "琥珀"]
    static func title(_ key: String) -> String {
        if key.hasPrefix("Original.") { return "最初の壁紙" }
        return names[key] ?? "マイフォト"
    }
    static func source(_ key: String) -> URL {
        if choices.contains(key) {
            if let image = Bundle.main.url(forResource: key, withExtension: "jpg", subdirectory: "Wallpapers") {
                return image
            }
            // The Swift package also runs outside an app bundle. Keep the build machine's path out of releases.
            #if DEBUG
                let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent()
            #else
                let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            #endif
            return root.appendingPathComponent("Artwork/Wallpapers").appendingPathComponent(key + ".jpg")
        }
        return photos.appendingPathComponent((key as NSString).lastPathComponent)
    }
    static func save(_ library: Library) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(library).write(to: settings, options: .atomic)
    }
    static func load() throws -> Library {
        if FileManager.default.fileExists(atPath: settings.path) {
            var saved = try JSONDecoder().decode(Library.self, from: Data(contentsOf: settings))
            guard !saved.draft.layouts.isEmpty, saved.active?.layouts.isEmpty != true else {
                throw KiriError("テンプレートがありません。")
            }
            saved.draft.addMissingPresets()
            saved.active?.addMissingPresets()
            return saved
        }
        var library = Library()
        if let screen = NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen),
            let key = try? importPhoto(url, original: true)
        {
            library.photos = [key]
            library.draft.current.wallpaper = key
            library.draft.current.effects = Effects(blur: 0, dim: 0.13)
        }
        return library
    }
    static func importPhoto(_ url: URL, original: Bool = false) throws -> String {
        guard url.isFileURL, let image = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(image) > 0,
            CGImageSourceCreateThumbnailAtIndex(
                image, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 32,
                ] as CFDictionary) != nil
        else { throw KiriError("画像を読み込めませんでした。JPEG・PNG・HEIC などを選んでください。") }
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let key = (original ? "Original" : UUID().uuidString) + "." + url.pathExtension
        let destination = photos.appendingPathComponent(key)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: url, to: destination)
        }
        return key
    }
}
struct KiriError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Renderer {
    static let queue = DispatchQueue(label: "Kiri.wallpaper", qos: .userInitiated)
    static let context = CIContext(options: [.cacheIntermediates: false])
    static func thumbnail(_ key: String, maxPixels: Int) -> CGImage? {
        guard let image = CGImageSourceCreateWithURL(Storage.source(key) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            image, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }
    static func render(_ layout: Layout, on display: Display, maxWidth: Int? = nil) throws -> CGImage {
        let e = layout.effects
        let w = min(maxWidth ?? display.width, display.width)
        let scale = Double(w) / Double(display.width)
        let h = Int((Double(display.height) * scale).rounded())
        let bar = e.blackBar ? (display.bar * display.scale * scale).rounded() : 0
        let corner = e.corners * display.scale * scale
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        let rect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) - bar)
        guard let image = thumbnail(layout.wallpaper, maxPixels: max(w, h) * 2), rect.height > 0 else {
            throw KiriError("元の壁紙を開けません。別の画像をお試しください。")
        }
        let src = CIImage(cgImage: image)
        let factor = max(full.width / src.extent.width, full.height / src.extent.height)
        let transform = CGAffineTransform(
            translationX: (full.width - src.extent.width * factor) / 2,
            y: (full.height - src.extent.height * factor) / 2
        ).scaledBy(x: factor, y: factor)
        var photo = src.transformed(by: transform).cropped(to: full)
        let blur = display.radius(e) * scale
        if blur > 0.1 {
            photo = photo.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: full)
        }
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let bitmap = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let rendered = context.createCGImage(photo, from: full, format: .RGBA8, colorSpace: color)
        else {
            throw KiriError("画像を生成できませんでした。")
        }
        bitmap.setFillColor(CGColor(gray: 0, alpha: 1))
        bitmap.fill(full)
        bitmap.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
        bitmap.clip()
        bitmap.draw(rendered, in: full)
        if e.dim > 0 {
            bitmap.setFillColor(CGColor(gray: 0, alpha: e.dim))
            bitmap.fill(rect)
        }
        guard let output = bitmap.makeImage() else { throw KiriError("画像を生成できませんでした。") }
        return output
    }
    static func file(_ layout: Layout, on d: Display) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: Storage.output, withIntermediateDirectories: true)
        let date = try Storage.source(layout.wallpaper).resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
        let e = layout.effects
        let key = [
            "v1", layout.wallpaper, String(date?.timeIntervalSince1970 ?? 0), String(d.width), String(d.height),
            String(d.bar), String(d.scale), String(d.radius(e)), String(e.dim), String(e.corners), String(e.blackBar),
        ]
        .joined(separator: "|")
        let name = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let url = Storage.output.appendingPathComponent(name + ".png")
        if !fm.fileExists(atPath: url.path) {
            let cg = try render(layout, on: d)
            let partial = Storage.output.appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: partial) }
            guard
                let dst = CGImageDestinationCreateWithURL(partial as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw KiriError("壁紙の保存先を作成できません。") }
            CGImageDestinationAddImage(dst, cg, nil)
            guard CGImageDestinationFinalize(dst) else { throw KiriError("壁紙を保存できませんでした。") }
            try fm.moveItem(at: partial, to: url)
        }
        return url
    }
}
