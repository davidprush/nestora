// Simple drawing instructions, so the window, the PNG and the SVG all show the same picture.
import Foundation
#if canImport(CoreText)
import CoreGraphics
import CoreText
import ImageIO
#endif

public struct Drawing: Sendable {
    /// 0...6 are folder colours; below zero are the text, muted text and background colours.
    public enum Tint { public static let text = -1, muted = -2, ground = -3 }
    public enum Mark: Sendable {
        case line(CGPoint, CGPoint, Int, Double, Double)
        case curve(CGPoint, CGPoint, CGPoint, CGPoint, Int, Double, Double)
        case dot(CGPoint, Double, Int, Double, String)
        case text(CGPoint, String, Double, Bool, Int, Bool)      // centre-left (or centred) anchor
        case tag(CGRect, String, Double, Bool, Bool)             // small label plate; the last flag marks the selection
    }
    public var size: CGSize, marks: [Mark] = []
    public init(size: CGSize) { self.size = size }
    /// The folder or file nearest to a point.
    public func hit(_ p: CGPoint) -> String? {
        var best: (Double, String)?
        for m in marks {
            if case .dot(let c, let r, _, _, let id) = m, !id.isEmpty { let d = hypot(c.x - p.x, c.y - p.y) - r; if d < 9, d < best?.0 ?? 99 { best = (d, id) } }
        }
        return best?.1
    }
    static let palette = ["#38bdf8", "#34d399", "#fbbf24", "#c084fc", "#22d3ee", "#fb7185", "#8fb4ff"]
    static func hex(_ t: Int) -> String { t >= 0 ? palette[t % 7] : ["#ebf5ff", "#9dc0e0", "#070d16"][-t - 1] }
    public var svg: String {
        func f(_ x: Double) -> String { fixed(x, 1) }
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var o = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(f(size.width)) \(f(size.height))\" font-family=\"monospace\"><rect width=\"100%\" height=\"100%\" fill=\"\(Drawing.hex(Tint.ground))\"/>"
        for m in marks {
            switch m {
            case .line(let a, let b, let c, let w, let al): o += "<line x1=\"\(f(a.x))\" y1=\"\(f(a.y))\" x2=\"\(f(b.x))\" y2=\"\(f(b.y))\" stroke=\"\(Drawing.hex(c))\" stroke-width=\"\(f(w))\" opacity=\"\(fixed(al, 2))\"/>"
            case .curve(let a, let b, let c, let d, let t, let w, let al): o += "<path d=\"M\(f(a.x)) \(f(a.y))C\(f(b.x)) \(f(b.y)) \(f(c.x)) \(f(c.y)) \(f(d.x)) \(f(d.y))\" fill=\"none\" stroke=\"\(Drawing.hex(t))\" stroke-width=\"\(f(w))\" opacity=\"\(fixed(al, 2))\"/>"
            case .dot(let c, let r, let t, let al, _): o += "<circle cx=\"\(f(c.x))\" cy=\"\(f(c.y))\" r=\"\(f(r))\" fill=\"\(Drawing.hex(t))\" opacity=\"\(fixed(al, 2))\"/>"
            case .text(let p, let s, let z, let b, let t, let mid): o += "<text x=\"\(f(p.x))\" y=\"\(f(p.y + z * 0.35))\" font-size=\"\(f(z))\" fill=\"\(Drawing.hex(t))\"\(b ? " font-weight=\"700\"" : "")\(mid ? " text-anchor=\"middle\"" : "")>\(esc(s))</text>"
            case .tag(let r, let s, let z, let b, _): o += "<text x=\"\(f(r.minX + 4))\" y=\"\(f(r.midY + z * 0.35))\" font-size=\"\(f(z))\" fill=\"\(Drawing.hex(Tint.text))\"\(b ? " font-weight=\"700\"" : "")>\(esc(s))</text>"
            }
        }
        return o + "</svg>\n"
    }
    #if canImport(CoreText)
    public func png(scale: Double = 2) -> Data? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0, w * h < 100_000_000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func col(_ t: Int, _ a: Double = 1) -> CGColor { let v = Int(Drawing.hex(t).dropFirst(), radix: 16)!; return CGColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: a) }
        func text(_ s: String, _ p: CGPoint, _ z: Double, _ b: Bool, _ t: Int, mid: Bool) {
            let font = CTFontCreateWithName((b ? "Menlo-Bold" : "Menlo-Regular") as CFString, z, nil)
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): col(t)]))
            c.saveGState(); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            c.textPosition = CGPoint(x: p.x - (mid ? CTLineGetTypographicBounds(l, nil, nil, nil) / 2 : 0), y: p.y + z * 0.35)
            CTLineDraw(l, c); c.restoreGState()
        }
        c.scaleBy(x: scale, y: -scale); c.translateBy(x: 0, y: -size.height)
        c.setFillColor(col(Tint.ground)); c.fill(CGRect(origin: .zero, size: size))
        for m in marks {
            switch m {
            case .line(let a, let b, let t, let w, let al): c.setStrokeColor(col(t, al)); c.setLineWidth(w); c.move(to: a); c.addLine(to: b); c.strokePath()
            case .curve(let a, let b, let d, let e, let t, let w, let al): c.setStrokeColor(col(t, al)); c.setLineWidth(w); c.move(to: a); c.addCurve(to: e, control1: b, control2: d); c.strokePath()
            case .dot(let p, let r, let t, let al, _): c.setFillColor(col(t, al)); c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            case .text(let p, let s, let z, let b, let t, let mid): text(s, p, z, b, t, mid: mid)
            case .tag(let r, let s, let z, let b, _): c.setFillColor(col(Tint.ground, 0.78)); c.fill(r); text(s, CGPoint(x: r.minX + 4, y: r.midY), z, b, Tint.text, mid: false)
            }
        }
        let d = NSMutableData()
        guard let i = c.makeImage(), let o = CGImageDestinationCreateWithData(d, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(o, i, nil)
        return CGImageDestinationFinalize(o) ? d as Data : nil
    }
    #endif
}
