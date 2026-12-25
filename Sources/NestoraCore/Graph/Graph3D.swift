// The 3D map: folders branch out from the centre and files float around their folder.
import Foundation

public struct Camera: Equatable, Sendable {
    public var yaw = 0.5, pitch = 0.98, zoom = 1.0, pan = CGSize.zero
    public init() {}
}
public struct Graph3D: Sendable {
    struct Point: Sendable { let x: Double, y: Double, z: Double, r: Double, tint: Int, label: String, id: String, level: Int }
    var points: [Point] = [], links: [(a: Int, b: Int, tint: Int, file: Bool)] = [], reach = 1.0

    /// Large folders keep the picture light: files past the limit are drawn as a sample.
    public init(_ root: FolderNode, limit: Int = 1500) {
        var rng = Mersenne(seed: 11), pts: [Point] = [], lk: [(a: Int, b: Int, tint: Int, file: Bool)] = []
        let share = min(1, Double(limit) / Double(max(1, root.count)))
        func add(_ p: Point) -> Int { pts.append(p); return pts.count - 1 }
        func leaves(_ n: FolderNode, _ x: Double, _ y: Double, _ z: Double, _ at: Int, _ tint: Int, _ out: Double) {
            for f in n.files.prefix(max(1, Int(Double(n.files.count) * share))) {
                let u = rng.random() * 2 * .pi, v = acos(2 * rng.random() - 1), q = 16 + rng.random() * 22
                let i = add(Point(x: x * (1 + out) + q * sin(v) * cos(u), y: y * (1 + out) + q * cos(v), z: z * (1 + out) + q * sin(v) * sin(u), r: 2.3, tint: tint, label: "", id: "f:" + f.id, level: 9))
                lk.append((at, i, tint, true))
            }
        }
        let c = add(Point(x: 0, y: 0, z: 0, r: 11, tint: Drawing.Tint.text, label: root.name, id: "/", level: 0)), tops = root.folders.filter { $0.count > 0 }, n = tops.count
        leaves(root, 0, 0, 0, c, 6, 0)
        func branch(_ f: FolderNode, _ parent: Int, _ th: Double, _ ph: Double, _ y0: Double, _ r: Double, _ level: Int, _ spread: Double) {
            let x = r * cos(th) * cos(ph), z = r * sin(th) * cos(ph)
            let i = add(Point(x: x, y: y0, z: z, r: level == 1 ? 8 : level == 2 ? 5.5 : 4, tint: f.tint, label: "\(f.name) \(f.count)", id: f.path, level: level))
            lk.append((parent, i, f.tint, false))
            let kids = f.folders.filter { $0.count > 0 }
            leaves(f, x, y0, z, i, f.tint, kids.isEmpty && level == 1 ? 0.09 : 0)
            for (j, k) in kids.enumerated() { branch(k, i, th + (Double(j) - Double(kids.count - 1) / 2) * spread / Double(max(1, level)), ph, y0 * 1.35 + (j % 2 == 0 ? -20 : 26), r + (level == 1 ? 68 : 46), level + 1, min(0.62, 2 * .pi / Double(max(1, n)) / Double(max(1, kids.count)) * 1.3)) }
        }
        for (i, t) in tops.enumerated() {
            let r = n > 5 ? 105.0 : 92, ph = (i % 2 == 1 ? 1.0 : -1) * (n > 5 ? 0.42 : 0.3)
            branch(t, c, Double(i) / Double(n) * 2 * .pi + 0.5, ph, r * sin(ph) * 1.5, r, 1, 0.62)
        }
        points = pts; links = lk
        reach = max(150, pts.filter { $0.level < 9 }.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }.max() ?? 150)
    }
    public func draw(size: CGSize, camera: Camera = Camera(), selected: String = "") -> Drawing {
        var d = Drawing(size: size)
        let w = size.width, h = size.height, k = min(w / 400, h / 400) * camera.zoom * 170 / reach
        let ca = cos(camera.yaw), sa = sin(camera.yaw), cb = cos(camera.pitch), sb = sin(camera.pitch)
        struct P { let c: CGPoint, s: Double, z: Double }
        let pr = points.map { p -> P in
            let x = p.x * 0.93, y = p.y * 1.2, z = p.z * 1.2, a = x * ca - z * sa, b = x * sa + z * ca, c = y * cb - b * sb, e = y * sb + b * cb, s = 560 / max(60, 560 + e)
            return P(c: CGPoint(x: w / 2 + camera.pan.width + a * s * k, y: h / 2 + camera.pan.height + c * s * k), s: s, z: e)
        }
        for l in links { d.marks.append(.line(pr[l.a].c, pr[l.b].c, l.tint, l.file ? 0.6 : 1.7, l.file ? 0.28 : 0.75)) }
        for i in points.indices.sorted(by: { pr[$0].z > pr[$1].z }) {
            let p = points[i], r = p.r * pr[i].s * max(0.7, min(1.6, k)), sel = !selected.isEmpty && p.id == selected
            if sel { d.marks.append(.dot(pr[i].c, r + 3.5, Drawing.Tint.text, 0.95, "")) }
            d.marks.append(.dot(pr[i].c, r, p.tint, min(1, max(0.4, pr[i].s * 0.85)), p.id))
        }
        // Labels take the first free place around their point; crowded small ones are left out.
        var used: [CGRect] = []
        for i in points.indices.filter({ points[$0].level < 4 }).sorted(by: { (points[$0].id == selected ? -1 : points[$0].level) < (points[$1].id == selected ? -1 : points[$1].level) }) {
            let p = points[i], fs = p.level >= 2 ? 11.5 : 13.0, t = Graph2D.short(p.label, 26), tw = Double(t.count) * fs * 0.61 + 8, c = pr[i].c
            var best: CGRect?, over = Double.infinity
            for (ox, oy) in [(9.0, -7.0), (-tw - 9, -7), (-tw / 2, -26), (-tw / 2, 11), (9, 10), (-tw - 9, 10), (9, -26), (-tw - 9, -26), (-tw / 2, 30), (-tw / 2, -44)] {
                let r = CGRect(x: min(w - tw - 4, max(4, c.x + ox)), y: min(h - 20, max(4, c.y + oy)), width: tw, height: 17), o = used.reduce(0.0) { let q = $1.intersection(r); return $0 + (q.isNull ? 0 : q.width * q.height) }
                if o < over { over = o; best = r }
                if o == 0 { break }
            }
            guard let r = best, over == 0 || p.level < 2 || p.id == selected else { continue }
            used.append(r)
            d.marks.append(.tag(r, t, fs, p.level < 2, p.id == selected && !selected.isEmpty))
        }
        return d
    }
}
