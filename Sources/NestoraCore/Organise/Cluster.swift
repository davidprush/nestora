// Groups files by what they say (TF-IDF or local embeddings) or by gaps between dates. No outside library.
import Foundation

/// Python's generator, so a given folder clusters the same way it did in Dirlume.
struct Mersenne {
    private var mt = [UInt32](repeating: 0, count: 624), i = 624
    init(seed: UInt32) {
        func initGen(_ s: UInt32) { mt[0] = s; for k in 1..<624 { mt[k] = 1812433253 &* (mt[k - 1] ^ (mt[k - 1] >> 30)) &+ UInt32(k) } }
        initGen(19650218)
        var a = 1
        for _ in 0..<624 { mt[a] = (mt[a] ^ ((mt[a - 1] ^ (mt[a - 1] >> 30)) &* 1664525)) &+ seed; a += 1; if a >= 624 { mt[0] = mt[623]; a = 1 } }
        for _ in 0..<623 { mt[a] = (mt[a] ^ ((mt[a - 1] ^ (mt[a - 1] >> 30)) &* 1566083941)) &- UInt32(a); a += 1; if a >= 624 { mt[0] = mt[623]; a = 1 } }
        mt[0] = 0x8000_0000
    }
    mutating func next() -> UInt32 {
        if i >= 624 {
            for k in 0..<624 { let y = (mt[k] & 0x8000_0000) | (mt[(k + 1) % 624] & 0x7fff_ffff); mt[k] = mt[(k + 397) % 624] ^ (y >> 1) ^ (y & 1 == 0 ? 0 : 0x9908_b0df) }
            i = 0
        }
        var y = mt[i]; i += 1
        y ^= y >> 11; y ^= (y << 7) & 0x9d2c_5680; y ^= (y << 15) & 0xefc6_0000; y ^= y >> 18
        return y
    }
    mutating func random() -> Double { let a = Double(next() >> 5), b = Double(next() >> 6); return (a * 67108864 + b) / 9007199254740992 }
    mutating func below(_ n: Int) -> Int { let bits = Int.bitWidth - n.leadingZeroBitCount; var r = Int(next() >> UInt32(32 - bits)); while r >= n { r = Int(next() >> UInt32(32 - bits)) }; return r }
}

enum Cluster {
    /// A sparse vector that keeps the order its terms were met in, so every run adds up in the same order.
    struct Vec {
        private(set) var keys: [Int] = [], values: [Double] = [], at: [Int: Int] = [:]
        init() {}
        init(_ p: [(Int, Double)]) { for (k, x) in p { add(k, x) } }
        var count: Int { keys.count }
        var isEmpty: Bool { keys.isEmpty }
        mutating func add(_ k: Int, _ x: Double) { if let i = at[k] { values[i] += x } else { at[k] = keys.count; keys.append(k); values.append(x) } }
        mutating func scale(_ n: Double) { for i in values.indices { values[i] /= n } }
    }
    /// A running total that keeps the lost low digits, as Python's sum does.
    struct Total {
        private var s = 0.0, c = 0.0
        mutating func add(_ x: Double) { let t = s + x; c += abs(s) >= abs(x) ? (s - t) + x : (x - t) + s; s = t }
        var value: Double { s + c }
    }
    static let stop = Set("a about above after again all also am an and any are as at be because been before being below between both but by can could did do does doing down during each few for from further had has have having he her here hers him his how i if in into is it its itself just me more most my no nor not now of off on once only or other our out over own same she should so some such than that the their them then there these they this those through to too under until up very was we were what when where which while who whom why will with would you your yours file files document page pages new copy final draft untitled image img dsc scan scanned http https www com pdf docx xlsx txt jpg png data info folder folders misc stuff desktop downloads documents old deep dump phone temp tmp".split(separator: " ").map(String.init))
    private static let word = Rx(#"[^\W\d_]{3,}"#)
    static func tokens(_ t: String) -> [String] { Array(word.all(t.lowercased()).lazy.map(\.string).filter { !stop.contains($0) }.prefix(3000)) }
    static func docText(_ f: FileNode, _ fa: Facts?) -> String {
        let stem = Names.splitExt(f.name).stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " "), dir = f.parent.replacingOccurrences(of: "/", with: " ")
        return ([stem, stem, stem, dir, dir] + (fa.map { [$0.topic, $0.project] } ?? []) + [f.excerpt.cprefix(4000)]).joined(separator: " ")
    }
    static func unit(_ v: Vec) -> Vec { var t = Total(); for x in v.values { t.add(x * x) }; let n = sqrt(t.value); var o = v; if n != 0 { o.scale(n) }; return o }
    static func dot(_ a: Vec, _ b: Vec) -> Double {
        if a.count > b.count { return dot(b, a) }
        var t = Total()
        for i in a.keys.indices { if let j = b.at[a.keys[i]] { t.add(a.values[i] * b.values[j]) } }
        return t.value
    }
    private static func docFreq(_ docs: [[String]]) -> Counter { var c = Counter(); for d in docs { for t in pySorted(Set(d)) { c.add(t) } }; return c }
    static func tfidf(_ docs: [[String]]) -> [Vec] {
        let df = docFreq(docs), n = docs.count
        var vocab: [String: (Int, Double)] = [:]
        for (t, c) in df.mostCommon where n < 4 || Double(c) < max(2, 0.6 * Double(n)) { if vocab.count >= 5000 { break }; vocab[t] = (vocab.count, log(Double(1 + n) / Double(1 + c)) + 1) }
        return docs.map { d in
            let tf = Counter(d.filter { vocab[$0] != nil })
            return unit(Vec(tf.keys.map { (vocab[$0]!.0, (1 + log(Double(tf[$0]))) * vocab[$0]!.1) }))
        }
    }
    static func chooseK(_ n: Int, _ k: Int) -> Int { k > 0 ? max(1, min(k, n)) : n > 3 ? max(2, min(12, Int(sqrt(Double(n) / 2).rounded(.toNearestOrEven)))) : 1 }
    static func kmeans(_ v: [Vec], _ kIn: Int, op: Operation? = nil) throws -> [Int] {
        let n = v.count
        if n == 0 { return [] }
        let k = max(1, min(kIn, n))
        var rnd = Mersenne(seed: 7), centers = [v[rnd.below(n)]], dist = v.map { 1 - dot($0, centers[0]) }
        while centers.count < k {
            var sum = Total()
            for d in dist { sum.add(d * d) }
            let total = sum.value
            if total <= 0 { break }
            let r = rnd.random() * total
            var acc = 0.0, pick = 0
            for (i, d) in dist.enumerated() { acc += d * d; if acc >= r { pick = i; break } }
            centers.append(v[pick])
            for i in v.indices { dist[i] = min(dist[i], 1 - dot(v[i], centers.last!)) }
        }
        var labels = [Int](repeating: 0, count: n)
        for _ in 0..<20 {
            try op?.check()
            var changed = false
            for i in v.indices {
                var best = 0, bs = -Double.infinity
                for c in centers.indices { let s = dot(v[i], centers[c]); if s > bs { best = c; bs = s } }
                if best != labels[i] { labels[i] = best; changed = true }
            }
            var sums = [Vec](repeating: Vec(), count: centers.count)
            for i in v.indices { for (t, x) in zip(v[i].keys, v[i].values) { sums[labels[i]].add(t, x) } }
            for c in centers.indices where !sums[c].isEmpty { centers[c] = unit(sums[c]) }
            if !changed { break }
        }
        return labels
    }
    /// Ward linkage. Used up to 1,500 files.
    static func agglomerative(_ v: [Vec], _ k: Int, op: Operation? = nil) throws -> [Int] {
        let n = v.count
        if n <= max(1, k) { return Array(0..<n) }
        let sq = v.map { dot($0, $0) }
        var D = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for a in 0..<n { try op?.check(); for b in (a + 1)..<max(n, a + 1) { let x = max(0, sq[a] + sq[b] - 2 * dot(v[a], v[b])); D[a][b] = x; D[b][a] = x } }
        var size = [Int](repeating: 1, count: n), alive = Array(0..<n), members = (0..<n).map { [$0] }
        func rowBest(_ i: Int) -> (Int, Double) { var bj = -1, bd = Double.infinity; for j in alive where j != i && D[i][j] < bd { bj = j; bd = D[i][j] }; return (bj, bd) }
        var best = (0..<n).map(rowBest)
        while alive.count > max(1, k) {
            try op?.check()
            let i = alive.min { best[$0].1 == best[$1].1 ? $0 < $1 : best[$0].1 < best[$1].1 }!, j = best[i].0, dij = D[i][j]
            let ni = Double(size[i]), nj = Double(size[j])
            for c in alive where c != i && c != j { let nc = Double(size[c]), x = ((ni + nc) * D[i][c] + (nj + nc) * D[j][c] - nc * dij) / (ni + nj + nc); D[i][c] = x; D[c][i] = x }
            size[i] += size[j]; members[i] += members[j]; members[j] = []
            alive.removeAll { $0 == j }
            for c in alive { if c == i || best[c].0 == i || best[c].0 == j { best[c] = rowBest(c) } else if D[c][i] < best[c].1 { best[c] = (i, D[c][i]) } }
        }
        var out = [Int](repeating: 0, count: n)
        for (lab, c) in alive.enumerated() { for m in members[c] { out[m] = lab } }
        return out
    }
    static func names(_ labels: [Int], _ docs: [[String]]) -> [Int: String] {
        let df = docFreq(docs), n = Double(docs.count)
        var by: [Int: [Int]] = [:], order: [Int] = []
        for (i, l) in labels.enumerated() { if by[l] == nil { order.append(l) }; by[l, default: []].append(i) }
        let counts = by.mapValues { ix in docFreq(ix.map { docs[$0] }) }
        var out: [Int: String] = [:], used = Set<String>()
        for lab in order.enumerated().sorted(by: { let a = counts[$0.element]!.total, b = counts[$1.element]!.total; return a == b ? $0.offset < $1.offset : a > b }).map(\.element) {
            let c = counts[lab]!, size = Double(by[lab]!.count)
            let scored = c.keys.map { ($0, Double(c[$0]) / size * log(1 + n / Double(df[$0]))) }.sorted { $0.1 == $1.1 ? cpLess($0.0, $1.0) : $0.1 > $1.1 }.map(\.0)
            var terms = Array(scored.filter { Double(c[$0]) >= max(1, size * 0.2) }.prefix(2))
            if terms.isEmpty { terms = Array(scored.prefix(2)) }
            let s = Names.slugify(terms.joined(separator: " ")), base = s.isEmpty ? "misc" : s
            var name = base, k = 2
            while used.contains(name) { name = "\(base)-\(k)"; k += 1 }
            used.insert(name); out[lab] = name
        }
        return out
    }
    static func byContent(_ files: [FileNode], _ facts: [String: Facts], k: Int, agglomerate: Bool, op: Operation?) throws -> [String: [String]] {
        let docs = files.map { tokens(docText($0, facts[$0.id])) }, v = tfidf(docs), kk = chooseK(files.count, k)
        let labels = agglomerate && files.count <= 1500 ? try agglomerative(v, kk, op: op) : try kmeans(v, kk, op: op), nm = names(labels, docs)
        return Dictionary(uniqueKeysWithValues: zip(files, labels).map { ($0.id, [nm[$1]!]) })
    }
    static func byEmbedding(_ files: [FileNode], _ facts: [String: Facts], k: Int, server: ModelServer, model: String, op: Operation?) throws -> [String: [String]] {
        let texts = files.map { docText($0, facts[$0.id]) }
        let v = try server.embed(texts, model: model, op: op).map { unit(Vec($0.enumerated().filter { $0.element != 0 }.map { ($0.offset, $0.element) })) }
        let labels = try kmeans(v, chooseK(files.count, k), op: op), nm = names(labels, texts.map(tokens))
        return Dictionary(uniqueKeysWithValues: zip(files, labels).map { ($0.id, [nm[$1]!]) })
    }
    static func byDate(_ files: [FileNode], _ facts: [String: Facts], gap: Int = 3) -> [String: [String]] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        var out: [String: [String]] = [:], dated: [(day: Int, y: Int, m: Int, d: Int, f: FileNode)] = []
        for f in files {
            let fd = facts[f.id]?.date ?? "", p = (fd.isEmpty ? f.mtime : fd).split(separator: "-").map { Int($0) }
            let y = p.first.flatMap { $0 } ?? 0, m = p.count > 1 ? p[1] ?? 0 : 1, d = p.count > 2 ? p[2] ?? 0 : 1
            guard !p.contains(nil), 1...9999 ~= y, 1...12 ~= m, d >= 1, let date = cal.date(from: DateComponents(year: y, month: m, day: d)), cal.component(.day, from: date) == d else { out[f.id] = ["undated"]; continue }
            dated.append((Int((date.timeIntervalSince1970 / 86400).rounded()), y, m, d, f))
        }
        dated.sort { $0.day == $1.day ? cpLess($0.f.rel, $1.f.rel) : $0.day < $1.day }
        var groups: [ArraySlice<(day: Int, y: Int, m: Int, d: Int, f: FileNode)>] = [], start = 0
        for i in dated.indices where i > 0 && dated[i].day - dated[i - 1].day > gap { groups.append(dated[start..<i]); start = i }
        if !dated.isEmpty { groups.append(dated[start...]) }
        for g in groups {
            let a = g.first!, b = g.last!, iso = { (y: Int, m: Int, d: Int) in String(format: "%04d-%02d-%02d", y, m, d) }
            let span = a.day == b.day ? iso(a.y, a.m, a.d) : a.y == b.y && a.m == b.m ? iso(a.y, a.m, a.d) + String(format: "–%02d", b.d) : "\(iso(a.y, a.m, a.d))–\(iso(b.y, b.m, b.d))"
            let top = Names.slugify(Counter(g.map { facts[$0.f.id]?.topic ?? "" }).mostCommon.first?.0 ?? "")
            for x in g { out[x.f.id] = [String(a.y), top.isEmpty || top == "general" ? span : "\(span) \(top)"] }
        }
        return out
    }
}
