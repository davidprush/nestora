// Files whose names are almost the same, plus perceptual dHash image similarity — bounded-parallel and cached.
import Foundation
#if canImport(ImageIO) && canImport(CoreGraphics)
import ImageIO
import CoreGraphics
#endif

public final class SimilarHashCache: @unchecked Sendable {
    private let db: Database
    private let lock = NSLock()
    public init(_ path: String) throws {
        db = try Database(path)
        FS.chmod(path, 0o600)
        try db.run("CREATE TABLE IF NOT EXISTS dhash (k TEXT PRIMARY KEY, hash INTEGER, used REAL)")
    }
    private func key(_ root: String, _ f: FileNode) -> String {
        Hash.sha256("dh1\0\(root)/\(f.rel)\0\(f.size)\0\(f.mtimeNs)")
    }
    public func get(_ root: String, _ f: FileNode) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard let r = try? db.run("SELECT hash FROM dhash WHERE k = ?", [.text(key(root, f))]).first else { return nil }
        let v = r[0].int
        return UInt64(bitPattern: Int64(v))
    }
    public func put(_ root: String, _ items: [(FileNode, UInt64)]) {
        guard !items.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        try? db.transaction {
            for (f, h) in items {
                try db.run("INSERT OR REPLACE INTO dhash (k, hash, used) VALUES (?, ?, ?)", [.text(key(root, f)), .int(Int(Int64(bitPattern: h))), .real(now)])
            }
        }
    }
}

public enum Similar {
    private static let tail = Rx(#"(?:[\s_-]+(?:v\d+|rev\d*|final|draft|copy|kopie|copie|edited|new|\(\d+\)|\d{1,2}))+$"#, Rx.i)
    private static let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"]

    static func stem(_ name: String) -> String {
        var s = (name.contains(".") ? name.rpart(".").head : name).lowercased()
        for _ in 0..<4 { let n = tail.sub(s, ""); if n == s { break }; s = n }
        return s.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || CharacterSet.decimalDigits.contains($0)) }.map(String.init).joined()
    }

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

    private static func trigrams(_ s: String) -> [String] {
        let chars = Array(s)
        if chars.count < 3 { return [s] }
        var out: [String] = []
        out.reserveCapacity(chars.count - 2)
        for i in 0...(chars.count - 3) { out.append(String(chars[i..<(i + 3)])) }
        return out
    }

    /// Compute 64-bit perceptual difference hash (9x8 grayscale) for an image file.
    public static func imageDHash(_ path: String) -> UInt64? {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = 9, h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hash: UInt64 = 0
        var bit: UInt64 = 1
        for y in 0..<h {
            for x in 0..<(w - 1) {
                if pixels[y * w + x] > pixels[y * w + x + 1] { hash |= bit }
                bit <<= 1
            }
        }
        return hash
        #else
        return nil
        #endif
    }

    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    /// Bounded-parallel perceptual image similarity using 4x16-bit LSH bands (Hamming distance <= maxDistance).
    public static func imageGroups(_ t: Tree, maxDistance: Int = 5, limit: Int = 100, cachePath: String? = nil, workers: Int = 0) -> [[String]] {
        let images = t.files.filter { imageExts.contains($0.ext.lowercased()) && $0.size > 0 }
        guard images.count > 1 else { return [] }
        let cache = try? SimilarHashCache(cachePath ?? AppPaths.cache + "/similar-dhash.sqlite")
        let cap = max(1, min(workers > 0 ? workers : max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)), images.count))

        var hashed: [(FileNode, UInt64)] = []
        var todo: [FileNode] = []
        for f in images {
            if let h = cache?.get(t.root, f) { hashed.append((f, h)) } else { todo.append(f) }
        }
        if !todo.isEmpty {
            let lock = NSLock()
            var nextIdx = 0
            var computed: [(FileNode, UInt64)] = []
            let group = DispatchGroup()
            let queue = DispatchQueue(label: "nestora.similar.dhash", qos: .utility, attributes: .concurrent)
            for _ in 0..<min(cap, todo.count) {
                group.enter()
                queue.async {
                    defer { group.leave() }
                    while true {
                        lock.lock(); let i = nextIdx; nextIdx += 1; lock.unlock()
                        if i >= todo.count { break }
                        let f = todo[i]
                        #if canImport(ObjectiveC)
                        let h = autoreleasepool { imageDHash(t.root + "/" + f.rel) }
                        #else
                        let h = imageDHash(t.root + "/" + f.rel)
                        #endif
                        if let h { lock.lock(); computed.append((f, h)); lock.unlock() }
                    }
                }
            }
            group.wait()
            cache?.put(t.root, computed)
            hashed.append(contentsOf: computed)
        }
        guard hashed.count > 1 else { return [] }

        // Multi-band LSH on 4x16-bit bands eliminates O(N^2) comparisons
        var bands: [[UInt16: [Int]]] = Array(repeating: [:], count: 4)
        for (idx, item) in hashed.enumerated() {
            let h = item.1
            for b in 0..<4 {
                let key = UInt16((h >> (b * 16)) & 0xFFFF)
                bands[b][key, default: []].append(idx)
            }
        }
        var visited = Set<Int>()
        var out: [[String]] = []
        for i in 0..<hashed.count where !visited.contains(i) {
            var candidates = Set<Int>()
            let h = hashed[i].1
            for b in 0..<4 {
                let key = UInt16((h >> (b * 16)) & 0xFFFF)
                if let list = bands[b][key] {
                    for c in list.prefix(64) where c > i && !visited.contains(c) { candidates.insert(c) }
                }
            }
            var groupMembers: [String] = [hashed[i].0.rel]
            for c in candidates.sorted() {
                if hammingDistance(h, hashed[c].1) <= maxDistance {
                    visited.insert(c)
                    groupMembers.append(hashed[c].0.rel)
                }
            }
            if groupMembers.count > 1 {
                visited.insert(i)
                out.append(pySorted(groupMembers))
                if out.count >= limit { break }
            }
        }
        return out
    }

    public static func groups(_ t: Tree, threshold: Double = 0.88, limit: Int = 200, includeImages: Bool = false, cachePath: String? = nil, workers: Int = 0) -> [[String]] {
        struct Key: Hashable, Sendable { let ext: String, stem: String }
        var by: [Key: [String]] = [:], order: [Key] = []
        for f in t.files {
            let k = Key(ext: f.ext, stem: stem(f.name))
            if k.stem.isEmpty { continue }
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(f.rel)
        }
        var out = order.compactMap { by[$0]!.count > 1 ? by[$0] : nil }
        if out.count >= limit { return Array(out.prefix(limit)) }

        // Trigram + length-bucketed candidate index processed in bounded-parallel per extension bucket
        let byExt = Dictionary(grouping: order, by: \.ext)
        let exts = pySorted(byExt.keys)
        let cap = max(1, min(workers > 0 ? workers : max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)), max(1, exts.count)))
        let bucketResults = LockBox<[Int: [[String]]]>(value: [:])
        let nextIdx = LockBox<Int>(value: 0)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "nestora.similar.stems", qos: .utility, attributes: .concurrent)
        let byCopy = by

        for _ in 0..<cap {
            group.enter()
            queue.async {
                defer { group.leave() }
                while true {
                    let i = nextIdx.withLock { v -> Int in let c = v; v += 1; return c }
                    if i >= exts.count { break }
                    let ext = exts[i]
                    let ks = (byExt[ext] ?? []).sorted { cpLess($0.stem, $1.stem) }
                    if ks.count < 2 { continue }
                    // Inverted trigram index limits candidate checks to likely matches instead of O(N^2)
                    var inverted: [String: [Int]] = [:]
                    for (idx, k) in ks.enumerated() {
                        for tg in Set(trigrams(k.stem)) { inverted[tg, default: []].append(idx) }
                    }
                    var seen = Set<Int>()
                    var localOut: [[String]] = []
                    for (idx, x) in ks.enumerated() where !seen.contains(idx) {
                        var candidateCounts: [Int: Int] = [:]
                        let xTris = Set(trigrams(x.stem))
                        for tg in xTris {
                            guard let postings = inverted[tg], postings.count <= 128 else { continue }
                            for j in postings where j > idx && !seen.contains(j) {
                                candidateCounts[j, default: 0] += 1
                            }
                        }
                        // Sort top candidate indices deterministically, capped at 39 comparisons per key
                        let topCandidates = candidateCounts.keys.sorted().prefix(39)
                        for j in topCandidates {
                            let y = ks[j]
                            if abs(x.stem.count - y.stem.count) <= 6, ratio(x.stem, y.stem) >= threshold {
                                seen.insert(j)
                                localOut.append((byCopy[x] ?? []) + (byCopy[y] ?? []))
                            }
                        }
                    }
                    if !localOut.isEmpty {
                        bucketResults.withLock { $0[i] = localOut }
                    }
                }
            }
        }
        group.wait()

        let map = bucketResults.withLock { $0 }
        for i in 0..<exts.count {
            if let rows = map[i] {
                out.append(contentsOf: rows)
                if out.count >= limit { break }
            }
        }
        if includeImages && out.count < limit {
            let imgGroups = imageGroups(t, limit: limit - out.count, cachePath: cachePath, workers: workers)
            out.append(contentsOf: imgGroups)
        }
        return Array(out.prefix(limit))
    }

    private final class LockBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(value: T) { self.value = value }
        func withLock<R>(_ body: (inout T) -> R) -> R {
            lock.lock(); defer { lock.unlock() }
            return body(&value)
        }
    }
}
