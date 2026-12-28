// Identical files: matched by size, then bounded-parallel 64 KB head+tail, then bounded-parallel full SHA-256 with persistent cache.
import Foundation

public struct IdenticalGroup: Sendable {
    public var id: String, sha256: String, size: Int, members: [String], keeper: String, reason: String, project: [String], reportOnly: Bool
    public var extras: [String] { members.filter { $0 != keeper && !project.contains($0) } }
    public var reclaim: Int { size * extras.count }
    var json: JSON {
        ["id": .string(id), "sha256": .string(sha256), "size": .int(size), "members": .strs(members), "keeper": .string(keeper),
         "reason": .string(reason), "project": .strs(project), "report_only": .bool(reportOnly)]
    }
}

/// Persistent SQLite hash cache keyed by path, size and modification time. Kept outside the scanned folder.
public final class IdenticalHashCache: @unchecked Sendable {
    private let db: Database
    private let lock = NSLock()
    public init(_ path: String) throws {
        db = try Database(path)
        FS.chmod(path, 0o600)
        try db.run("CREATE TABLE IF NOT EXISTS hashes (k TEXT PRIMARY KEY, head_tail TEXT, sha256 TEXT, used REAL)")
    }
    private func key(_ root: String, _ e: Identical.Entry) -> String {
        Hash.sha256("id1\0\(root)/\(e.rel)\0\(e.size)\0\(e.mtimeNs)")
    }
    public func headTail(_ root: String, _ e: Identical.Entry) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let r = try? db.run("SELECT head_tail FROM hashes WHERE k = ? AND head_tail != ''", [.text(key(root, e))]).first else { return nil }
        return r[0].string
    }
    public func sha256(_ root: String, _ e: Identical.Entry) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let r = try? db.run("SELECT sha256 FROM hashes WHERE k = ? AND sha256 != ''", [.text(key(root, e))]).first else { return nil }
        return r[0].string
    }
    public func put(_ root: String, headTails: [(Identical.Entry, String)], shas: [(Identical.Entry, String)]) {
        guard !headTails.isEmpty || !shas.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        try? db.transaction {
            for (e, ht) in headTails {
                let k = key(root, e)
                try db.run("INSERT INTO hashes (k, head_tail, sha256, used) VALUES (?, ?, '', ?) ON CONFLICT(k) DO UPDATE SET head_tail = excluded.head_tail, used = excluded.used", [.text(k), .text(ht), .real(now)])
            }
            for (e, s) in shas {
                let k = key(root, e)
                try db.run("INSERT INTO hashes (k, head_tail, sha256, used) VALUES (?, '', ?, ?) ON CONFLICT(k) DO UPDATE SET sha256 = excluded.sha256, used = excluded.used", [.text(k), .text(s), .real(now)])
            }
        }
    }
}

public enum Identical {
    static let prefilter = 64 * 1024
    public struct Entry: Sendable {
        public var rel: String, name: String, parent: String, size: Int, mtimeNs: Int, project = "", copies = false
        public init(rel: String, name: String, parent: String, size: Int, mtimeNs: Int, project: String = "", copies: Bool = false) {
            self.rel = rel; self.name = name; self.parent = parent; self.size = size; self.mtimeNs = mtimeNs; self.project = project; self.copies = copies
        }
    }
    struct Key: Comparable {
        let parts: [Int], mtime: Int, path: String
        static func < (a: Key, b: Key) -> Bool {
            if a.parts != b.parts { return a.parts.lexicographicallyPrecedes(b.parts) }
            return a.mtime != b.mtime ? a.mtime < b.mtime : cpLess(a.path, b.path)
        }
    }
    private static let marked = Rx(#"(\(\d+\)|\[\d+\]|\bcopy\b|\bkopie\b|\bcopie\b|\bduplicate\b)"#, Rx.i), trail = Rx(#"([ _-]\d{1,2})$"#)
    static func nameScore(_ name: String) -> [Int] {
        let stem = TidyNames.splitExt(name).stem
        return [marked.test(stem) ? 1 : 0, TidyNames.check(name).bad ? 1 : 0, trail.test(stem) ? 1 : 0]
    }
    static func key(_ e: Entry) -> Key {
        Key(parts: [e.copies ? 1 : 0, e.project.isEmpty ? 1 : 0] + nameScore(e.name) + [e.rel.filter { $0 == "/" }.count], mtime: e.mtimeNs, path: e.rel.lowercased())
    }
    static func chooseKeeper(_ m: [Entry]) -> (Entry, String) {
        let ranked = m.map { (key($0), $0) }.sorted { $0.0 < $1.0 }
        guard ranked.count > 1 else { return (m[0], "only copy") }
        let a = ranked[0].0, b = ranked[1].0
        var why = "first by path"
        if a.parts[0] != b.parts[0] { why = "outside the copies folder" } else if a.parts[1] != b.parts[1] { why = "inside a project folder (never moved, so it stays)" } else if a.parts[2...4] != b.parts[2...4] { why = "cleanest name" } else if a.parts[5] != b.parts[5] { why = "shallowest path" } else if a.mtime != b.mtime { why = "oldest" }
        return (ranked[0].1, why)
    }
    static func headTail(_ path: String, _ size: Int) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var h = SHA()
        h.update((try? fh.read(upToCount: prefilter)) ?? Data())
        if size > 2 * prefilter { try? fh.seek(toOffset: UInt64(size - prefilter)) }
        if size > prefilter { h.update((try? fh.read(upToCount: prefilter)) ?? Data()) }
        return h.hex()
    }

    public struct Result: Sendable {
        public var groups: [IdenticalGroup] = [], counts: [String: Int] = [:], zeroByte: [String] = []
        public var totals: [String: Int] {
            let active = groups.filter { !$0.reportOnly }
            return counts.merging(["groups": active.count, "extras": active.reduce(0) { $0 + $1.extras.count }, "bytes": active.reduce(0) { $0 + $1.reclaim },
                                   "report_only": groups.count - active.count, "files": groups.reduce(0) { $0 + $1.members.count }]) { a, _ in a }
        }
    }

    private final class AtomicIndex: @unchecked Sendable {
        private let lock = NSLock()
        private var i = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; let v = i; i += 1; return v }
    }

    private final class BoxedMap<V>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [V?]
        init(_ n: Int) { values = Array(repeating: nil, count: n) }
        func set(_ i: Int, _ v: V) { lock.lock(); values[i] = v; lock.unlock() }
        func get(_ i: Int) -> V? { lock.lock(); defer { lock.unlock() }; return values[i] }
    }

    private static func boundedMap<T: Sendable, V: Sendable>(_ items: [T], workers: Int, op: Operation?, _ work: @escaping @Sendable (T) -> V?) throws -> [V?] {
        guard !items.isEmpty else { return [] }
        let cap = max(1, min(workers, items.count))
        if cap == 1 || items.count <= 2 {
            var out: [V?] = []
            out.reserveCapacity(items.count)
            for item in items {
                try op?.check()
                out.append(work(item))
            }
            return out
        }
        let next = AtomicIndex()
        let out = BoxedMap<V>(items.count)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "nestora.identical.workers", qos: .userInitiated, attributes: .concurrent)
        for _ in 0..<cap {
            group.enter()
            queue.async {
                defer { group.leave() }
                while !(op?.cancelled ?? false) {
                    let idx = next.next()
                    if idx >= items.count { break }
                    if let v = work(items[idx]) { out.set(idx, v) }
                }
            }
        }
        group.wait()
        try op?.check()
        return (0..<items.count).map { out.get($0) }
    }

    static func walk(_ root: String, only: [String], depth: Int, copies: String, units: Set<String>, op: Operation?) throws -> ([Entry], [String: Int], [String]) {
        var counts = ["placeholders": 0, "symlinks": 0, "hardlinks": 0, "zero_byte": 0, "bundles": 0, "project_files": 0]
        var out: [Entry] = [], zero: [String] = [], inodes: [String: [String]] = [:]
        try FS.walk(root) { relDir, dirs, files in
            try op?.check()
            let project = units.first { relDir.isUnder($0) } ?? ""
            dirs = dirs.filter { d in
                let rel = joinPath(relDir, d)
                if FS.isLink(root + "/" + rel) { counts["symlinks"]! += 1; return false }
                if d == stateDir || [".git", ".hg", ".svn"].contains(d) { return false }
                if relDir.isEmpty, d == copies || d == Sensitive.folder { return false }
                if !project.isEmpty, Projects.skipInUnit.contains(d) { return false }
                if project.isEmpty, d.hasPrefix("."), !units.contains(rel) { return false }
                if d.contains("."), Tidy.bundleExt.contains(d.rpart(".").tail.lowercased()), !units.contains(rel) { counts["bundles"]! += 1; return false }
                if !Tidy.leads(rel, only) { return false }
                return depth == 0 || rel.pathPrefixes.count < depth
            }
            for n in files {
                let rel = joinPath(relDir, n)
                guard Tidy.inScope(rel, only), let st = FS.lstat(root + "/" + rel) else { continue }
                if st.isLink { counts["symlinks"]! += 1; continue }
                if !st.isFile || Tidy.isJunk(n) { continue }
                if !Scanner.placeholder(n, st).isEmpty { counts["placeholders"]! += 1; continue }
                if n.hasPrefix(".") { continue }
                if st.size == 0 { counts["zero_byte"]! += 1; if project.isEmpty { zero.append(rel) }; continue }
                if st.raw.nlink > 1 { inodes["\(st.raw.dev):\(st.raw.ino)", default: []].append(rel) }
                if !project.isEmpty { counts["project_files"]! += 1 }
                out.append(Entry(rel: rel, name: n, parent: relDir, size: st.size, mtimeNs: st.mtimeNs, project: project))
            }
        }
        // Hard links are one file on disk: removing one frees nothing, so they are left alone.
        let linked = Set(inodes.values.filter { $0.count > 1 }.flatMap { $0 })
        if !linked.isEmpty { counts["hardlinks"] = linked.count; out.removeAll { linked.contains($0.rel) } }
        return (out, counts, zero)
    }

    public static func defaultWorkers(_ requested: Int = 0) -> Int {
        requested > 0 ? requested : max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    static func find(_ root: String, _ entries: [Entry], shaOf: (@Sendable (Entry) throws -> String)? = nil, cache: IdenticalHashCache? = nil, workers: Int = 0, stats: inout [String: Int], op: Operation?) throws -> [IdenticalGroup] {
        let cap = defaultWorkers(workers)
        let sizeBuckets = Dictionary(grouping: entries.filter { $0.size > 0 }, by: \.size).filter { $0.value.count > 1 }
        let stage1Candidates = sizeBuckets.values.flatMap { $0 }
        stats["stage1_in"] = entries.count
        stats["stage1_out"] = stage1Candidates.count

        // Stage 2: bounded-parallel 64 KB head+tail prefilter with cache
        var htHits = 0
        var htTodo: [Entry] = []
        var htMap: [String: String] = [:]
        for e in stage1Candidates {
            if let cached = cache?.headTail(root, e) {
                htMap[e.rel] = cached; htHits += 1
            } else {
                htTodo.append(e)
            }
        }
        let computedHT = try boundedMap(htTodo, workers: cap, op: op) { e -> (Entry, String)? in
            guard let h = headTail(root + "/" + e.rel, e.size) else { return nil }
            return (e, h)
        }.compactMap { $0 }
        for (e, h) in computedHT { htMap[e.rel] = h }

        var preBuckets: [String: [Entry]] = [:]
        for e in stage1Candidates {
            if let h = htMap[e.rel] { preBuckets["\(e.size):\(h)", default: []].append(e) }
        }
        let stage2Candidates = preBuckets.values.filter { $0.count > 1 }.flatMap { $0 }
        stats["stage2_out"] = stage2Candidates.count

        // Stage 3: bounded-parallel full SHA-256 with cache
        let hashFn: @Sendable (Entry) throws -> String = shaOf ?? { try Hash.file(root + "/" + $0.rel) }
        var shaHits = 0
        var shaTodo: [Entry] = []
        var shaMap: [String: String] = [:]
        for e in stage2Candidates {
            if shaOf == nil, let cached = cache?.sha256(root, e) {
                shaMap[e.rel] = cached; shaHits += 1
            } else {
                shaTodo.append(e)
            }
        }
        let computedSHA = try boundedMap(shaTodo, workers: cap, op: op) { e -> (Entry, String)? in
            guard let d = try? hashFn(e) else { return nil }
            return (e, d)
        }.compactMap { $0 }
        for (e, d) in computedSHA { shaMap[e.rel] = d }

        if shaOf == nil {
            cache?.put(root, headTails: computedHT, shas: computedSHA)
        }
        stats["cache_hits"] = htHits + shaHits
        stats["cache_misses"] = computedHT.count + computedSHA.count

        var groups: [IdenticalGroup] = []
        for cand in preBuckets.values where cand.count > 1 {
            var full: [String: [Entry]] = [:]
            for e in cand { if let d = shaMap[e.rel] { full[d, default: []].append(e) } }
            for (digest, ms) in full where ms.count > 1 {
                let members = ms.sorted { cpLess($0.rel, $1.rel) }
                let (keep, why) = chooseKeeper(members), proj = members.filter { !$0.project.isEmpty }.map(\.rel)
                groups.append(IdenticalGroup(id: "g" + digest.cprefix(12), sha256: digest, size: members[0].size, members: members.map(\.rel), keeper: keep.rel,
                                             reason: why, project: proj, reportOnly: proj.count == members.count))
            }
        }
        return groups.sorted { $0.reclaim != $1.reclaim ? $0.reclaim > $1.reclaim : cpLess($0.keeper.lowercased(), $1.keeper.lowercased()) }
    }

    public static func scan(_ root: String, only: [String] = [], depth: Int = 0, copies: String = "_Duplicates", shaOf: (@Sendable (Entry) throws -> String)? = nil,
                     units: Set<String>? = nil, cachePath: String? = nil, useCache: Bool = true, workers: Int = 0, op: Operation? = nil) throws -> Result {
        let us = units ?? Set(Projects.detectUnits(root).map(\.rel))
        var (es, counts, zero) = try walk(root, only: only, depth: depth, copies: copies, units: us, op: op)
        let cache = (useCache && shaOf == nil) ? try? IdenticalHashCache(cachePath ?? AppPaths.cache + "/identical-hash.sqlite") : nil
        let groups = try find(root, es, shaOf: shaOf, cache: cache, workers: workers, stats: &counts, op: op)
        return Result(groups: groups, counts: counts, zeroByte: zero)
    }

    static func saveIndex(_ root: String, _ res: Result, only: [String], depth: Int) throws {
        let p = root + "/\(stateDir)/identical/index.json"
        try FS.mkdirs(p.parentRel, mode: 0o700)
        FS.chmod(p.parentRel, 0o700)
        let j: JSON = ["version": 1, "created": .string(stamp()), "scope": ["only": .strs(only), "depth": .int(depth)],
                       "totals": .counts(res.totals), "groups": .array(res.groups.map(\.json))]
        try FS.writePrivate(p, j.canonical)
    }
    public static func confirmText(_ n: Int) -> String { "PERMANENTLY DELETE \(n) FILES" }
}
