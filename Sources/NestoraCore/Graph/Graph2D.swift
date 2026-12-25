// The flat map: folder, top folders, then what is inside them. A line's width is its number of files.
import Foundation

public enum Graph2D {
    public static func draw(_ root: FolderNode, size: CGSize, zoom: Double = 1, selected: String = "", maxRows: Int = 30) -> Drawing {
        var d = Drawing(size: size), rows: [(parent: Int, path: String, name: String, count: Int, tint: Int)] = []
        var tops = root.folders.filter { $0.count > 0 }.map { (path: $0.path, name: $0.name, count: $0.count, tint: $0.tint, kids: $0.folders.filter { $0.count > 0 }, own: $0.files.count) }
        if !root.files.isEmpty { tops.append(("", "Loose files", root.files.count, 6, [], root.files.count)) }
        let each = max(1, maxRows / max(1, tops.count))
        for (i, t) in tops.enumerated() {
            let big = t.kids.sorted { $0.count > $1.count }, keep = Set(big.prefix(each).map(\.path))
            for k in t.kids where keep.contains(k.path) { rows.append((i, k.path, k.name, k.count, t.tint)) }
            let rest = big.dropFirst(each)
            if !rest.isEmpty { rows.append((i, "", "\(rest.count) more folders", rest.reduce(0) { $0 + $1.count }, t.tint)) }
            if t.kids.isEmpty { rows.append((i, t.path, t.path.isEmpty ? "at the top level" : "files here", t.count, t.tint)) }
            else if t.own > 0 { rows.append((i, t.path, "files here", t.own, t.tint)) }
        }
        if rows.isEmpty { return d }
        let w = size.width, h = size.height, x0 = w * 0.08, x1 = w * 0.4, x2 = w * 0.71, gap = (h - 60) / Double(rows.count), most = Double(max(1, root.count))
        let ys = rows.indices.map { 30 + gap * (Double($0) + 0.5) }, thick = { (n: Int) in max(1.5, Double(n) / most * 27) }
        func z(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x0 + (x - x0) * zoom, y: h / 2 + (y - h / 2) * zoom) }
        let ty = tops.indices.map { i in let m = rows.indices.filter { rows[$0].parent == i }.map { ys[$0] }; return m.reduce(0, +) / Double(max(1, m.count)) }
        for (i, t) in tops.enumerated() { d.marks.append(.curve(z(x0, h / 2), z(x0 + w * 0.16, h / 2), z(x1 - w * 0.16, ty[i]), z(x1, ty[i]), t.tint, thick(t.count) * zoom, 0.45)) }
        for (i, r) in rows.enumerated() { d.marks.append(.curve(z(x1, ty[r.parent]), z(x1 + w * 0.145, ty[r.parent]), z(x2 - w * 0.145, ys[i]), z(x2, ys[i]), r.tint, thick(r.count) * zoom, 0.5)) }
        let fs = min(13.5, max(8, gap * 0.8)) * max(0.7, zoom)
        for (i, r) in rows.enumerated() {
            let p = z(x2, ys[i]), rad = min(gap * 0.46, 4 + (Double(r.count) / most * 248).squareRoot() * 0.9) * zoom, sel = !r.path.isEmpty && r.path == selected
            if sel { d.marks.append(.dot(p, rad + 3, Drawing.Tint.text, 1, "")) }
            d.marks.append(.dot(p, rad, r.tint, 1, r.path))
            let room = Int((w - p.x - rad - 14) / (fs * 0.61)) - String(r.count).count - 1
            d.marks.append(.text(CGPoint(x: p.x + rad + 7, y: p.y), short(r.name, room) + " \(r.count)", fs, sel, Drawing.Tint.text, false))
        }
        let tgap = tops.count > 1 ? zip(ty.dropFirst(), ty).map(-).min()! : h
        for (i, t) in tops.enumerated() {
            let p = z(x1, ty[i]), rad = min(tgap * 0.32, 7 + (Double(t.count) / most * 248).squareRoot()) * zoom
            d.marks.append(.dot(p, rad + 3, Drawing.Tint.ground, 1, "")); d.marks.append(.dot(p, rad, t.tint, 1, t.path))
            if tgap > 24 { d.marks.append(.text(CGPoint(x: p.x, y: p.y - rad - 9), short(t.name, 24) + " \(t.count)", 14 * max(0.7, zoom), true, Drawing.Tint.text, true)) }
            else { d.marks.append(.text(CGPoint(x: p.x + rad + 5, y: p.y - fs * 0.8), short(t.name, 18), fs * 0.95, true, Drawing.Tint.text, false)) }
        }
        d.marks.append(.dot(z(x0, h / 2), 22 * zoom, Drawing.Tint.text, 1, "/"))
        d.marks.append(.text(CGPoint(x: x0, y: h / 2 + 38 * zoom), "\(root.count) files", 14 * max(0.7, zoom), true, Drawing.Tint.text, true))
        return d
    }
    public static func short(_ s: String, _ n: Int) -> String { s.count <= max(3, n) ? s : s.prefix(max(2, n - 1)) + "…" }
}
