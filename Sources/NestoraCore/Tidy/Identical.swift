// Identical files: matched by size, then both ends, then the full SHA-256. The kept copy is chosen by fixed rules.
import Foundation

public struct IdenticalGroup {
    public var id: String, sha256: String, size: Int, members: [String], keeper: String, reason: String, project: [String], reportOnly: Bool
    public var extras: [String] { members.filter { $0 != keeper && !project.contains($0) } }
    public var reclaim: Int { size * extras.count }
    var json: JSON {
        ["id": .string(id), "sha256": .string(sha256), "size": .int(size), "members": .strs(members), "keeper": .string(keeper),
         "reason": .string(reason), "project": .strs(project), "report_only": .bool(reportOnly)]
    }
}

public enum Identical {
    static let prefilter = 64 * 1024
    public struct Entry { var rel: String, name: String, parent: String, size: Int, mtimeNs: Int, project = "", copies = false }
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

    public struct Result {
        public var groups: [IdenticalGroup] = [], counts: [String: Int] = [:], zeroByte: [String] = []
        public var totals: [String: Int] {
            let active = groups.filter { !$0.reportOnly }
            return counts.merging(["groups": active.count, "extras": active.reduce(0) { $0 + $1.extras.count }, "bytes": active.reduce(0) { $0 + $1.reclaim },
                                   "report_only": groups.count - active.count, "files": groups.reduce(0) { $0 + $1.members.count }]) { a, _ in a }
        }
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

    static func find(_ root: String, _ entries: [Entry], shaOf: (Entry) throws -> String, op: Operation?) throws -> [IdenticalGroup] {
        var groups: [IdenticalGroup] = []
        for (size, same) in Dictionary(grouping: entries.filter { $0.size > 0 }, by: \.size) where same.count > 1 {
            var pre: [String: [Entry]] = [:]
            for e in same { try op?.check(); if let k = headTail(root + "/" + e.rel, size) { pre[k, default: []].append(e) } }
            for cand in pre.values where cand.count > 1 {
                var full: [String: [Entry]] = [:]
                for e in cand { try op?.check(); if let d = try? shaOf(e) { full[d, default: []].append(e) } }
                for (digest, ms) in full where ms.count > 1 {
                    let members = ms.sorted { cpLess($0.rel, $1.rel) }
                    let (keep, why) = chooseKeeper(members), proj = members.filter { !$0.project.isEmpty }.map(\.rel)
                    groups.append(IdenticalGroup(id: "g" + digest.cprefix(12), sha256: digest, size: size, members: members.map(\.rel), keeper: keep.rel,
                                                 reason: why, project: proj, reportOnly: proj.count == members.count))
                }
            }
        }
        return groups.sorted { $0.reclaim != $1.reclaim ? $0.reclaim > $1.reclaim : cpLess($0.keeper.lowercased(), $1.keeper.lowercased()) }
    }
    public static func scan(_ root: String, only: [String] = [], depth: Int = 0, copies: String = "_Duplicates", shaOf: ((Entry) throws -> String)? = nil,
                     units: Set<String>? = nil, op: Operation? = nil) throws -> Result {
        let us = units ?? Set(Projects.detectUnits(root).map(\.rel))
        let (es, counts, zero) = try walk(root, only: only, depth: depth, copies: copies, units: us, op: op)
        return Result(groups: try find(root, es, shaOf: shaOf ?? { try Hash.file(root + "/" + $0.rel) }, op: op), counts: counts, zeroByte: zero)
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
