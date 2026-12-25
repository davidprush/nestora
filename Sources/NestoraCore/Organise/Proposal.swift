// A reorganisation proposal: for each file, where it would go. Building or editing one never touches the disk.
import Foundation

public struct Spec: Equatable {
    public var method: String, inner: String?, overrides: [(String, String)] = []
    public static func == (a: Spec, b: Spec) -> Bool { a.key == b.key }
    public init(_ method: String, inner: String? = nil, overrides: [(String, String)] = []) { self.method = method; self.inner = inner; self.overrides = overrides }
    public init(parse text: String) throws {
        let parts = text.split(separator: ",").map(String.init), head = (parts.first ?? "").split(separator: ">", maxSplits: 1).map { String($0).trimmed }
        method = try Methods.get(head.first ?? "").id
        inner = head.count > 1 && !head[1].isEmpty ? try Methods.get(head[1]).id : nil
        for p in parts.dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1).map { String($0).trimmed }
            overrides.append((kv[0], try Methods.get(kv.count > 1 ? kv[1] : "").id))
        }
    }
    public var key: String { method + (inner.map { ">" + $0 } ?? "") + overrides.map { ",\($0.0)=\($0.1)" }.joined() }
    public var label: String {
        func n(_ id: String) -> String { (try? Methods.get(id).name) ?? id }
        return n(method) + (inner.map { " > " + n($0) } ?? "") + (overrides.isEmpty ? "" : " (" + overrides.map { "\($0.0): \(n($0.1))" }.joined(separator: ", ") + ")")
    }
}

public struct Proposal: Identifiable {
    public var id: String, label: String, spec: Spec, targets: [String: String], edits = 0, naming: NamingConvention?, algorithm = "rules", origin = ""
    static func newID() -> String { "p" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(7) }

    /// What decides the folders, for the Compare tab. Keeping, flattening and sorting by type follow fixed rules and a calendar
    /// follows dates, whatever algorithm is chosen for the arrangements that depend on what a file is about.
    public var groupedBy: String {
        if !["rules", "llm", "hybrid"].contains(algorithm) { return algorithm }
        let used = Set([spec.method] + (spec.inner.map { [$0] } ?? []) + spec.overrides.map(\.1)), fixed: Set = ["keep", "flatten", "type"]
        return used.isSubset(of: fixed) ? "rules" : used.isSubset(of: fixed.union(["chrono"])) ? "date" : algorithm
    }

    public var folders: [String] { pySorted(Set(targets.values.flatMap { $0.parentRel.pathPrefixes })) }
    public func files(under folder: String) -> [String] { targets.filter { $0.value.hasPrefix(folder + "/") }.map(\.key) }
    private static func clean(_ name: String) throws -> String {
        let c = name.trimmed.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: "\0", with: "")
        if c.isEmpty || c == "." || c == ".." { throw NestoraError(.invalid, "The name is empty.") }
        return c
    }
    private static func folder(_ f: String) throws -> String {
        let t = f.trimmed
        if t.isEmpty || t == "/" || t == "." { return "" }
        guard let s = Names.safeRelative(t) else { throw NestoraError(.invalid, "'\(t)' is not a folder inside the chosen folder.") }
        return s
    }
    public mutating func renameFile(_ id: String, _ name: String) throws {
        guard let old = targets[id] else { return }
        var c = try Proposal.clean(name)
        let ext = Names.splitExt(old.baseName).ext
        if Names.splitExt(c).ext.isEmpty, !ext.isEmpty { c += "." + ext }
        try place(id, joinPath(old.parentRel, c))
    }
    public mutating func moveFile(_ id: String, _ folder: String) throws {
        guard let old = targets[id] else { return }
        try place(id, joinPath(try Proposal.folder(folder), old.baseName))
    }
    private mutating func place(_ id: String, _ t: String) throws {
        let was = targets[id]
        targets[id] = t
        do { try fix(id) } catch { targets[id] = was; throw error }
        edits += 1
    }
    public mutating func renameFolder(_ folder: String, _ name: String) throws { try reprefix(folder, joinPath(folder.parentRel, try Proposal.clean(name))) }
    public mutating func moveFolder(_ folder: String, _ parent: String) throws {
        let p = try Proposal.folder(parent)
        if p.isUnder(folder) { throw NestoraError(.invalid, "A folder cannot move inside itself.") }
        try reprefix(folder, joinPath(p, folder.baseName))
    }
    private mutating func reprefix(_ old: String, _ new: String) throws {
        let ids = pySorted(files(under: old)), was = targets
        if ids.isEmpty { throw NestoraError(.missing, "No folder '\(old)' in this proposal.") }
        for i in ids { targets[i] = new + String(targets[i]!.dropFirst(old.count)) }
        do { for i in ids { try fix(i) } } catch { targets = was; throw error }
        edits += 1
    }
    /// Keeps names unique next to other files and folders.
    mutating func fix(_ id: String) throws {
        let t = targets[id]!, parent = t.parentRel, pl = parent.lowercased()
        let others = targets.filter { $0.key != id }.values.map { $0.lowercased() }, files = Set(others)
        for p in pl.pathPrefixes where files.contains(p) { throw NestoraError(.invalid, "'\(p)' is a file, not a folder.") }
        var taken = Set<String>()
        for x in others {
            if x.parentRel == pl { taken.insert(x.baseName) }
            if pl.isEmpty || x.hasPrefix(pl + "/") { let r = pl.isEmpty ? x : String(x.dropFirst(pl.count + 1)); if let i = r.firstIndex(of: "/") { taken.insert(String(r[..<i])) } }
        }
        targets[id] = joinPath(parent, Names.dedupe(t.baseName, taken))
    }
    public struct Stats { public var files = 0, folders = 0, topLevel = 0, depth = 0, moved = 0, renamed = 0, unchanged = 0, largest = 0, top: [(String, Int)] = []; public init() {} }
    public func stats(_ tree: Tree) -> Stats {
        var s = Stats(), top = Counter(), sizes = Counter()
        let by = tree.byID
        s.files = targets.count; s.folders = folders.count
        for (id, t) in targets.sorted(by: { cpLess($0.value, $1.value) }) {
            guard let f = by[id] else { continue }
            s.depth = max(s.depth, t.filter { $0 == "/" }.count)
            if f.parent != t.parentRel { s.moved += 1 }
            if !f.name.same(t.baseName) { s.renamed += 1 }
            if f.rel.same(t) { s.unchanged += 1 }
            top.add(t.contains("/") ? String(t.prefix { $0 != "/" }) : "(root)"); sizes.add(t.parentRel)
        }
        s.top = top.mostCommon; s.topLevel = s.top.count; s.largest = sizes.mostCommon.first?.1 ?? 0
        return s
    }
    var json: JSON {
        ["id": .string(id), "label": .string(label), "spec": .string(spec.key), "targets": .object(targets.mapValues { .string($0) }), "edits": .int(edits), "naming": naming?.json ?? .null, "algorithm": .string(algorithm), "origin": .string(origin)]
    }
    init(json j: JSON) throws {
        id = j["id"].text; label = j["label"].text; spec = try Spec(parse: j["spec"].text); targets = j["targets"].obj.compactMapValues(\.str)
        edits = j["edits"].int ?? 0; naming = j["naming"].isObject ? try NamingConvention(json: j["naming"]) : nil; algorithm = j["algorithm"].text; origin = j["origin"].text
    }
    init(id: String = Proposal.newID(), label: String, spec: Spec, targets: [String: String], naming: NamingConvention?, algorithm: String, origin: String) {
        self.id = id; self.label = label; self.spec = spec; self.targets = targets; self.naming = naming; self.algorithm = algorithm; self.origin = origin
    }

    // MARK: building
    static let defaults: [Spec] = [Spec("para"), Spec("hierarchy"), Spec("johnny"), Spec("chrono"), Spec("type"), Spec("project"), Spec("access"), Spec("keep"),
                                   Spec("para", inner: "chrono"), Spec("para", overrides: [("Projects", "project"), ("Archives", "chrono")]), Spec("flatten")]
    static func context(_ f: FileNode, _ fa: Facts, stem: String, date: String, jd: String, seq: Int) -> NameContext {
        var c = NameContext(f.name, ext: f.ext, stem: stem, date: date, project: fa.project, topic: fa.topic)
        c.kind = fa.kind; c.para = fa.para; c.jd = jd; c.seq = seq
        return c
    }
    static func fileName(_ f: FileNode, _ fa: Facts, _ conv: NamingConvention?, jd: String = "", seq: Int = 0) -> String {
        guard let conv else { return Names.standardize(fa.newName, f.ext, f.name) }
        let proposed = fa.newName.isEmpty ? "" : Names.splitExt(fa.newName).stem
        let stem = conv.useModelStems && !fa.stem.isEmpty ? fa.stem : proposed
        let found = Names.findDate(proposed) ?? Names.findDate(Names.splitExt(f.name).stem)
        let date = found ?? (conv.dateSource == "any" || (fa.kind == "Images" && fa.date != f.mtime) ? fa.date : "")
        return Naming.render(conv, context(f, fa, stem: stem, date: date, jd: jd, seq: seq))
    }
    private static let jdRx = Rx(#"^(\d{2}) "#)
    static func jd(_ parts: [String], _ n: Int) -> String {
        for p in parts.reversed() { if let m = jdRx.match(p) { return m[1]! + String(format: ".%02d", n) } }
        return ""
    }
    static func build(_ tree: Tree, _ facts: inout [String: Facts], _ spec: Spec, label: String? = nil, naming: NamingConvention? = nil,
                      assign: [String: [String]]? = nil, algorithm: String = "rules", rules: [UserRule] = []) throws -> Proposal {
        let list = tree.files.compactMap { facts[$0.id] }
        var segs = try assign ?? Methods.get(spec.method).assign(list)
        if assign == nil, spec.inner != nil || !spec.overrides.isEmpty {
            let over = Dictionary(spec.overrides, uniquingKeysWith: { $1 })
            for (bucket, items) in Dictionary(grouping: list, by: { segs[$0.id]?.first ?? "" }) {
                guard let inner = over[bucket] ?? spec.inner, inner != spec.method else { continue }
                let a = try Methods.get(inner).assign(items)
                for f in items { segs[f.id] = (bucket.isEmpty ? [] : [bucket]) + (a[f.id] ?? []) }
            }
        }
        var templates: [String: String] = [:]
        if !rules.isEmpty {
            let now = Date().timeIntervalSince1970
            for f in tree.files {
                let o = UserRule.evaluate(rules, f, facts[f.id], now: now)
                if o.rules.isEmpty { continue }
                for t in o.tags where !(facts[f.id]?.tags.contains(t) ?? true) { facts[f.id]!.tags.append(t) }
                if o.ignore { segs[f.id] = f.parent.split(separator: "/").map(String.init); templates[f.id] = "{orig}" }
                else { if let d = o.folder { segs[f.id] = d }; if !o.template.isEmpty { templates[f.id] = o.template } }
            }
        }
        var targets: [String: String] = [:], taken: [String: Set<String>] = [:], counters: [String: Int] = [:]
        for f in tree.files {
            guard let fa = facts[f.id] else { continue }
            let parts = (segs[f.id] ?? []).filter { !$0.isEmpty }, folder = parts.joined(separator: "/"), key = folder.lowercased()
            let n = (counters[key] ?? (naming?.seqStart ?? 1) - 1) + 1
            counters[key] = n
            let j = jd(parts, n)
            var name: String
            if let t = templates[f.id] {
                var c = naming ?? NamingConvention()
                c.template = Naming.dateLast(t); c.preset = t.trimmed == "{orig}" ? "keep" : "custom"
                name = Naming.render(c, context(f, fa, stem: fa.stem.isEmpty ? Names.splitExt(fa.newName).stem : fa.stem, date: fa.date, jd: j, seq: n))
            } else { name = fileName(f, fa, naming, jd: j, seq: n) }
            name = Names.dedupe(name, taken[key] ?? [])
            taken[key, default: []].insert(name.lowercased())
            targets[f.id] = joinPath(folder, name)
        }
        var p = Proposal(label: label ?? spec.label, spec: spec, targets: targets, naming: naming, algorithm: algorithm, origin: spec.key)
        let dirs = Set(p.folders.map { $0.lowercased() })
        for f in tree.files where dirs.contains(targets[f.id]?.lowercased() ?? "/") { try p.fix(f.id) }
        return p
    }
}
