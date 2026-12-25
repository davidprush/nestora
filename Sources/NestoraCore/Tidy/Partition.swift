// Splits a large tidy into parts that can be scanned, reviewed and applied one at a time, over days if needed.
// Identical files come first across the whole folder; the names of split folders come last.
import Foundation

public struct Part: Identifiable {
    public var id: String, label: String, kind: String, only: [String] = [], files: [String]?, dirs: [String]?, depth = 0, restOf = "", count = 0
    public var status = "pending", proposals = 0, hash = "", journal = "", updated = ""
    var signature: String { Hash.sha256((["kind": .string(kind), "only": .strs(only), "files": files.map { .strs($0) } ?? .null, "dirs": dirs.map { .strs($0) } ?? .null, "depth": .int(depth), "rest": .string(restOf)] as JSON).canonical) }
    public var finished: Bool { ["applied", "done", "skipped"].contains(status) }
    init(id: String, label: String, kind: String) { self.id = id; self.label = label; self.kind = kind }
    var json: JSON {
        ["id": .string(id), "label": .string(label), "kind": .string(kind), "only": .strs(only), "files": files.map { .strs($0) } ?? .null, "dirs": dirs.map { .strs($0) } ?? .null, "depth": .int(depth), "rest_of": .string(restOf),
         "count": .int(count), "status": .string(status), "proposals": .int(proposals), "hash": .string(hash), "journal": .string(journal), "updated": .string(updated)]
    }
    init(json j: JSON) {
        self.init(id: j["id"].text, label: j["label"].text, kind: j["kind"].text)
        only = j["only"].strings; files = j["files"].isNull ? nil : j["files"].strings; dirs = j["dirs"].isNull ? nil : j["dirs"].strings; depth = j["depth"].int ?? 0; restOf = j["rest_of"].text
        count = j["count"].int ?? 0; status = j["status"].str ?? "pending"; proposals = j["proposals"].int ?? 0; hash = j["hash"].text; journal = j["journal"].text; updated = j["updated"].text
    }
}

public struct Partition {
    public static let modes = ["subfolder", "count", "both"]
    public var root: String, by = "both", maxFiles = 50, parts: [Part] = [], created = stamp()
    static func path(_ root: String) -> String { "\(root)/\(stateDir)/partitions.json" }
    public func save() throws {
        try FS.mkdirs(Partition.path(root).parentRel, mode: 0o700)
        try FS.writePrivate(Partition.path(root), (["root": .string(root), "by": .string(by), "max_files": .int(maxFiles), "created": .string(created), "version": 1, "parts": .array(parts.map(\.json))] as JSON).pretty)
    }
    public static func load(_ rootIn: String) -> Partition? {
        let root = FS.resolve(rootIn)
        guard let j = JSON.load(path(root)), !j["parts"].arr.isEmpty else { return nil }
        var p = Partition(root: root, by: j["by"].str ?? "both", maxFiles: j["max_files"].int ?? 50, parts: j["parts"].arr.map(Part.init(json:)), created: j["created"].text)
        _ = p.reconcile()
        return p
    }
    public func index(_ id: String) throws -> Int { guard let i = parts.firstIndex(where: { $0.id == id }) else { throw NestoraError(.missing, "No part '\(id)'.") }; return i }
    public var next: Part? {
        let rest = parts.contains { $0.id != "final" && !$0.finished }
        for s in ["planned", "pending"] { if let p = parts.first(where: { $0.status == s && ($0.id != "final" || !rest) }) { return p } }
        return nil
    }
    public var finished: Int { parts.filter(\.finished).count }
    public mutating func mark(_ id: String, _ status: String) throws {
        guard ["pending", "planned", "applied", "done", "skipped"].contains(status) else { throw NestoraError(.invalid, "Unknown status '\(status)'.") }
        let i = try index(id); parts[i].status = status; parts[i].updated = stamp()
    }
    /// A part whose apply was undone goes back to pending.
    mutating func reconcile() -> Bool {
        let names = Set(Journal.list(root).map(\.baseName))
        var changed = false
        for i in parts.indices where !parts[i].journal.isEmpty && !names.contains(parts[i].journal) {
            if parts[i].status == "applied" || parts[i].status == "done" { parts[i].status = "pending"; parts[i].hash = "" }
            parts[i].journal = ""; changed = true
        }
        return changed
    }
    public func config(_ id: String, _ base: TidyConfig) throws -> TidyConfig {
        let x = parts[try index(id)]
        var c = base
        c.only = x.only; c.depth = x.depth; c.part = x.id; c.files = x.files.map(Set.init); c.dirs = x.dirs.map(Set.init)
        if x.kind == "slice", !x.restOf.isEmpty {
            // The last slice also takes files that arrived after the split.
            let folder = x.restOf == "." ? "" : x.restOf, listed = Set(parts.filter { $0.kind == "slice" && ($0.only.first ?? "") == folder }.flatMap { $0.files ?? [] })
            for e in FS.list(joinPath(root == "/" ? "" : root, folder)) ?? [] where e.isFile && !e.isLink && !e.name.hasPrefix(".") { let r = joinPath(folder, e.name); if !listed.contains(r) { c.files?.insert(r) } }
        }
        switch x.kind {
        case "final": c.renameFiles = false; c.stray = false; c.duplicates = false; c.sensitive = false; c.sensitiveAI = false
        case "dupes": c.renameFiles = false; c.renameFolders = false; c.stray = false; c.titles = false
        default: c.duplicates = false
        }
        return c
    }
    private struct Node { var files: [String] = [], kids: [String] = [], leaves: [String] = [] }
    public static func build(_ rootIn: String, by: String = "both", maxFiles: Int = 50, dupFolder: String = "_Duplicates") throws -> Partition {
        guard modes.contains(by) else { throw NestoraError(.invalid, "Split by 'subfolder', 'count' or 'both'.") }
        guard 20...100_000 ~= maxFiles else { throw NestoraError(.invalid, "Files per part must be between 20 and 100000.") }
        let root = try PathCheck.check(rootIn, .root, mustExist: true), units = Set(Projects.detectUnits(root).map(\.rel))
        var nodes: [String: Node] = [:]
        let low: (String, String) -> Bool = { cpLess($0.lowercased(), $1.lowercased()) }
        try FS.walk(root) { dir, dn, fn in
            var n = Node(), keep: [String] = []
            for d in dn.sorted(by: low) {
                let r = joinPath(dir, d)
                if d.hasPrefix(".") || FS.isLink(root + "/" + r) || (dir.isEmpty && (d == dupFolder || d == Sensitive.folder)) { continue }
                if units.contains(r) || Tidy.bundleExt.contains(d.contains(".") ? d.rpart(".").tail.lowercased() : "") { n.leaves.append(r) } else { n.kids.append(r); keep.append(d) }
            }
            dn = keep
            n.files = fn.filter { f in !f.hasPrefix(".") && !Tidy.isJunk(f) && FS.lstat(root + "/" + joinPath(dir, f))?.isFile == true }.map { joinPath(dir, $0) }.sorted(by: low)
            nodes[dir] = n
        }
        var totals: [String: Int] = [:]
        @discardableResult func total(_ r: String) -> Int { let n = nodes[r] ?? Node(), t = n.files.count + n.leaves.count + n.kids.reduce(0) { $0 + total($1) }; totals[r] = t; return t }
        total("")
        var parts: [Part] = [], splits: [String] = []
        func new(_ label: String, _ kind: String, _ f: (inout Part) -> Void) { var p = Part(id: String(format: "p%03d", parts.count + 1), label: label, kind: kind); f(&p); parts.append(p) }
        func split(_ rel: String) {
            let n = nodes[rel] ?? Node()
            if !rel.isEmpty { splits.append(rel) }
            if !n.files.isEmpty || !n.leaves.isEmpty {
                let size = by == "subfolder" ? max(1, n.files.count) : maxFiles
                let chunks = n.files.isEmpty ? [[]] : stride(from: 0, to: n.files.count, by: size).map { Array(n.files[$0..<min($0 + size, n.files.count)]) }
                for (i, c) in chunks.enumerated() {
                    new("\(rel.isEmpty ? "(top level)" : rel) · loose files" + (chunks.count > 1 ? " \(i + 1)/\(chunks.count) (\(c[0].baseName.cprefix(12)) … \(c.last!.baseName.cprefix(12)))" : ""), "slice") {
                        $0.only = rel.isEmpty ? [] : [rel]; $0.files = c; $0.dirs = i == 0 ? n.leaves : []; $0.depth = rel.isEmpty ? 1 : 0
                        $0.restOf = i == chunks.count - 1 ? (rel.isEmpty ? "." : rel) : ""; $0.count = c.count + (i == 0 ? n.leaves.count : 0)
                    }
                }
            }
            var pack: [String] = [], size = 0
            func flush() { if !pack.isEmpty { new(pack.count == 1 ? pack[0] : "\(pack[0]) + \(pack.count - 1) more folders", "folder") { $0.only = pack; $0.count = size } }; pack = []; size = 0 }
            for c in n.kids {
                let t = totals[c] ?? 0
                if by == "subfolder", rel.isEmpty { new(c, "folder") { $0.only = [c]; $0.count = t } }
                else if t > maxFiles, by != "subfolder" { flush(); split(c) }
                else if by == "count" { if size + t > maxFiles { flush() }; pack.append(c); size += t }
                else { new(c, "folder") { $0.only = [c]; $0.count = t } }
            }
            flush()
        }
        split("")
        var first = Part(id: "dupes", label: "whole folder · identical files across all parts (no renames)", kind: "dupes"), last = Part(id: "final", label: "whole folder · names of the folders that were split", kind: "final")
        first.dirs = []; first.count = totals[""] ?? 0
        let depth = { (s: String) in s.filter { $0 == "/" }.count }
        last.dirs = splits.sorted { depth($0) == depth($1) ? low($0, $1) : depth($0) > depth($1) }; last.count = splits.count
        return Partition(root: root, by: by, maxFiles: maxFiles, parts: [first] + parts + [last])
    }
    /// Splits again after the folder changed and keeps the progress of parts that are still the same.
    public static func rebuild(_ root: String, by: String? = nil, maxFiles: Int? = nil) throws -> Partition {
        let old = load(root)
        var p = try build(root, by: by ?? old?.by ?? "both", maxFiles: maxFiles ?? old?.maxFiles ?? 50)
        let prev = Dictionary((old?.parts ?? []).map { ($0.signature, $0) }, uniquingKeysWith: { a, _ in a })
        for i in p.parts.indices where p.parts[i].id != "final" { if let o = prev[p.parts[i].signature] { (p.parts[i].status, p.parts[i].proposals, p.parts[i].hash, p.parts[i].journal, p.parts[i].updated) = (o.status, o.proposals, o.hash, o.journal, o.updated) } }
        return p
    }
    static func scanned(_ root: String, _ id: String, _ n: Int) {
        guard var p = load(root), let i = try? p.index(id) else { return }
        if p.parts[i].status == "applied", !p.parts[i].journal.isEmpty, n == 0 { return }
        if p.parts[i].status != "applied" { p.parts[i].journal = "" }
        p.parts[i].status = n > 0 ? "planned" : "done"; p.parts[i].proposals = n; p.parts[i].hash = ""; p.parts[i].updated = stamp()
        try? p.save()
    }
    static func applied(_ root: String, _ id: String, _ hash: String, _ journal: String) {
        guard var p = load(root), let i = try? p.index(id) else { return }
        p.parts[i].status = "applied"; p.parts[i].hash = hash; p.parts[i].journal = journal; p.parts[i].updated = stamp()
        try? p.save()
    }
    public static func afterUndo(_ root: String) { if var p = JSON.load(path(root)).flatMap({ _ in load(root) }) { _ = p.reconcile(); try? p.save() } }
}
