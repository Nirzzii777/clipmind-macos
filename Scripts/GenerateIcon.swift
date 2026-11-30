import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
func bigEndian(_ value: UInt32) -> Data {
    Data([UInt8((value >> 24) & 255), UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255)])
}
let types = [16: ["icp4", "ic11"], 32: ["icp5", "ic12"], 128: ["ic07", "ic13"], 256: ["ic08", "ic14"], 512: ["ic09", "ic10"]]
var chunks = Data()
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let p = CGFloat(pixels)
        let rect = NSRect(x: p * 0.06, y: p * 0.06, width: p * 0.88, height: p * 0.88)
        let shape = NSBezierPath(roundedRect: rect, xRadius: p * 0.2, yRadius: p * 0.2)
        let gradient = NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.64, blue: 0.53, alpha: 1), ending: NSColor(srgbRed: 0.08, green: 0.38, blue: 0.33, alpha: 1))!
        gradient.draw(in: shape, angle: -60)
        let back = NSBezierPath(roundedRect: NSRect(x: p * 0.27, y: p * 0.39, width: p * 0.40, height: p * 0.37), xRadius: p * 0.055, yRadius: p * 0.055)
        NSColor.white.withAlphaComponent(0.55).setStroke(); back.lineWidth = p * 0.045; back.stroke()
        let front = NSBezierPath(roundedRect: NSRect(x: p * 0.38, y: p * 0.25, width: p * 0.39, height: p * 0.38), xRadius: p * 0.055, yRadius: p * 0.055)
        NSColor(srgbRed: 0.13, green: 0.51, blue: 0.43, alpha: 1).setFill(); front.fill()
        NSColor.white.setStroke(); front.lineWidth = p * 0.045; front.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let png = bitmap.representation(using: .png, properties: [:])!
        chunks.append(Data(types[size]![scale - 1].utf8))
        chunks.append(bigEndian(UInt32(png.count + 8)))
        chunks.append(png)
    }
}
var icon = Data("icns".utf8)
icon.append(bigEndian(UInt32(chunks.count + 8))); icon.append(chunks)
try icon.write(to: destination.appendingPathComponent("AppIcon.icns"))
let oldIconset = destination.appendingPathComponent("AppIcon.iconset")
if FileManager.default.fileExists(atPath: oldIconset.path) { try FileManager.default.removeItem(at: oldIconset) }
