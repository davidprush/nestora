// Files whose names differ only by a copy mark, version or date, or by a letter or two. For information only.
import Foundation

public enum Similar {
    private static let marks = Rx(#"\(\d+\)|\bcopy\b|\bkopie\b|\bfinal\b|\bv\d+(\.\d+)*\b|\d{4}[-_]?\d{2}[-_]?\d{2}"#), other = Rx("[^a-z0-9]+")
    static func stem(_ name: String) -> String { other.sub(marks.sub(Names.splitExt(name).stem.lowercased().replacingOccurrences(of: "_", with: " "), " "), " ").trimmed }
    /// Shared characters in matching runs, as a share of both lengths (Ratcliff-Obershelp).
    static func ratio(_ x: String, _ y: String) -> Double {
        let a = Array(x.utf8), b = Array(y.utf8)
        func run(_ i0: Int, _ i1: Int, _ j0: Int, _ j1: Int) -> Int {
            var best = (0, 0, 0), prev: [Int: Int] = [:]
            for i in i0..<i1 { var cur: [Int: Int] = [:]; for j in j0..<j1 where a[i] == b[j] { let k = (prev[j - 1] ?? 0) + 1; cur[j] = k; if k > best.2 { best = (i - k + 1, j - k + 1, k) } }; prev = cur }
            if best.2 == 0 { return 0 }
            return best.2 + run(i0, best.0, j0, best.1) + run(best.0 + best.2, i1, best.1 + best.2, j1)
        }
        return a.isEmpty && b.isEmpty ? 1 : 2 * Double(run(0, a.count, 0, b.count)) / Double(a.count + b.count)
    }
    public static func groups(_ t: Tree, threshold: Double = 0.88, limit: Int = 200) -> [[String]] {
        struct Key: Hashable { let ext: String, stem: String }
        var by: [Key: [String]] = [:], order: [Key] = []
        for f in t.files { let k = Key(ext: f.ext, stem: stem(f.name)); if k.stem.isEmpty { continue }; if by[k] == nil { order.append(k) }; by[k, default: []].append(f.rel) }
        var out = order.compactMap { by[$0]!.count > 1 ? by[$0] : nil }, seen = Set<Key>()
        let buckets = Dictionary(grouping: order) { $0.ext + "/" + $0.stem.prefix(1) }
        for b in pySorted(buckets.keys) {
            let ks = buckets[b]!.sorted { cpLess($0.stem, $1.stem) }.prefix(2000)
            for (i, x) in ks.enumerated() { for y in ks.dropFirst(i + 1).prefix(39) where !seen.contains(x) && abs(x.stem.count - y.stem.count) <= 6 && ratio(x.stem, y.stem) >= threshold { seen.insert(y); out.append(by[x]! + by[y]!) } }
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }
}
