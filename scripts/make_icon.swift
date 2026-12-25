// Draws the placeholder folder icon. Usage: swift scripts/make_icon.swift <folder.iconset>
import AppKit
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func color(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024; c.scaleBy(x: s, y: s)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)); c.setFillColor(color(0x0B1626)); c.fillPath()
    let f = CGMutablePath() // folder outline with a tab
    f.move(to: CGPoint(x: 250, y: 690)); f.addLine(to: CGPoint(x: 440, y: 690)); f.addLine(to: CGPoint(x: 500, y: 630)); f.addLine(to: CGPoint(x: 774, y: 630)); f.addLine(to: CGPoint(x: 774, y: 320)); f.addLine(to: CGPoint(x: 250, y: 320)); f.closeSubpath()
    c.setLineJoin(.round); c.setLineCap(.round); c.setLineWidth(40); c.setStrokeColor(color(0x38BDF8)); c.addPath(f); c.strokePath()
    c.setLineWidth(26); c.setStrokeColor(color(0x34D399)) // a small nest of folders
    for (x, y) in [(420.0, 400.0), (600.0, 400.0)] { c.move(to: CGPoint(x: 510, y: 540)); c.addLine(to: CGPoint(x: x, y: y)); c.strokePath() }
    for (x, y, k) in [(510.0, 540.0, 0x38BDF8), (420.0, 400.0, 0xFBBF24), (600.0, 400.0, 0x34D399)] { c.setFillColor(color(k)); c.fillEllipse(in: CGRect(x: x - 36, y: y - 36, width: 72, height: 72)) }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for n in [16, 32, 128, 256, 512] { for k in [1, 2] { try draw(n * k).write(to: URL(fileURLWithPath: "\(out)/icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png")) } }
