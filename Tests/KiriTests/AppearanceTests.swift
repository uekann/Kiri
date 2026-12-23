import AppKit
import XCTest

@testable import Kiri

final class AppearanceTests: XCTestCase {
    func testLegacyInkAndPureBlackAreDistinctAndPreserved() throws {
        let json = #"{"ink":true,"accent":14200,"panels":0.1,"thinClock":false,"japanese":false}"#
        var theme = try JSONDecoder().decode(Theme.self, from: Data(json.utf8))
        XCTAssertEqual(theme.foreground, 0x191B31)
        theme.foreground = 0
        theme.panelRGB = 0x0000FF
        theme.borderRGB = 0xFF0000
        theme.borderOpacity = 0.8
        theme.borderWidth = 2
        theme.rounded = false
        let result = try JSONDecoder().decode(Theme.self, from: JSONEncoder().encode(theme))
        XCTAssertEqual(theme, result)
        XCTAssertEqual(result.foreground, 0)
        XCTAssertTrue(result.darkText)
        XCTAssertEqual(result.outline, 0xFF0000)
        XCTAssertEqual(result.background, 0x0000FF)
    }

    @MainActor func testIndependentFillOutlineAndCornerRendering() throws {
        let width = 400
        let height = 180
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
        let old = NSGraphicsContext.current
        defer { NSGraphicsContext.current = old }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        var theme = Theme()
        theme.panelRGB = 0x0000FF
        theme.panels = 0.4
        theme.borderRGB = 0xFF0000
        theme.borderOpacity = 0.75
        theme.borderWidth = 4
        func draw(_ theme: Theme) throws -> NSBitmapImageRep {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            Painter(Double(width), Double(height), theme, Snapshot()).paint(.cpu)
            return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        }
        let round = try draw(theme)
        XCTAssertEqual(try XCTUnwrap(round.colorAt(x: 1, y: 1)).alphaComponent, 0, accuracy: 0.01)
        theme.rounded = false
        let square = try draw(theme)
        let border = try XCTUnwrap(square.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(border.redComponent, 0.8)
        XCTAssertEqual(border.alphaComponent, 0.85, accuracy: 0.03)
        let panel = try XCTUnwrap(square.colorAt(x: 10, y: 12)?.usingColorSpace(.sRGB))
        XCTAssertEqual(panel.blueComponent, 1, accuracy: 0.02)
        XCTAssertEqual(panel.alphaComponent, 0.4, accuracy: 0.02)
        theme.panels = 0
        let bare = try draw(theme)
        XCTAssertEqual(try XCTUnwrap(bare.colorAt(x: 1, y: 1)).alphaComponent, 0.75, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(bare.colorAt(x: 10, y: 12)).alphaComponent, 0, accuracy: 0.02)
    }
}
