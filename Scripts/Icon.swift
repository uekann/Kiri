import AppKit

let base = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
for width in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = width * scale
        let cg = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
        let mask = CGPath(
            roundedRect: CGRect(x: 90, y: 90, width: 844, height: 844), cornerWidth: 202, cornerHeight: 202,
            transform: nil)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(gray: 0, alpha: 0.4))
        cg.addPath(mask)
        cg.fillPath()
        cg.restoreGState()
        cg.addPath(mask)
        cg.clip()
        func gradient(_ colors: [UInt32], _ start: CGPoint, _ end: CGPoint) {
            let list = colors.map { n in
                CGColor(
                    red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255,
                    alpha: 1)
            }
            cg.drawLinearGradient(
                CGGradient(
                    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: list as CFArray, locations: nil)!,
                start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        gradient([0x14313e, 0x397773, 0x87d8bf], CGPoint(x: 512, y: 180), CGPoint(x: 360, y: 950))
        cg.saveGState()
        cg.addEllipse(in: CGRect(x: 310, y: 365, width: 404, height: 404))
        cg.clip()
        gradient([0xffb574, 0xffffd9], CGPoint(x: 512, y: 490), CGPoint(x: 512, y: 730))
        cg.restoreGState()
        for (i, rgb) in [[UInt32(0xdefbdf), 0x75dfbd], [0x499998, 0x318689], [0x162c43, 0x1c5b66]].enumerated() {
            let y = 510 - Double(i) * 118
            cg.saveGState()
            cg.move(to: CGPoint(x: 0, y: 0))
            cg.addLine(to: CGPoint(x: 0, y: y))
            cg.addCurve(
                to: CGPoint(x: 1024, y: y), control1: CGPoint(x: 375, y: y + (i == 1 ? -253 : 220)),
                control2: CGPoint(x: 710, y: y + (i == 1 ? 280 : -205)))
            cg.addLine(to: CGPoint(x: 1024, y: 0))
            cg.closePath()
            cg.clip()
            gradient(rgb, CGPoint(x: 256, y: y + 58), CGPoint(x: 690, y: y - 160))
            cg.restoreGState()
        }
        cg.addPath(mask)
        cg.setLineWidth(6)
        cg.setStrokeColor(CGColor(gray: 1, alpha: 0.23))
        cg.strokePath()
        let file = "icon_\(width)x\(width)" + (scale == 2 ? "@2x" : "") + ".png"
        try NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!.write(
            to: base.appendingPathComponent(file))
    }
}
