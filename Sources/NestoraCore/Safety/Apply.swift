// The only code that changes a folder. Nothing is overwritten, no symlink is followed, nothing leaves the root,
// every step is journalled first, and a failure or a cancel rolls everything back.
import Foundation

public typealias MovePair = (src: String, dst: String)

public struct Deletion { var src: String, size: Int, sha256: String, keeper: String, trash: Bool, keeperSha: String }

public enum Apply {
    static func inside(_ root: String, _ rel: String) throws -> String {
        guard let clean = Names.safeRelative(rel) else { throw NestoraError(.safety, "Unsafe path: \(rel)") }
        let parent = FS.resolve((root + "/" + clean).parentRel)
        guard parent.isUnder(root) else { throw NestoraError(.safety, "Path escapes the folder: \(rel)") }
        return root + "/" + clean
    }
    static func guardLocked(_ root: String, _ pairs: [MovePair]) throws {
        let p = Protector(root)
        for (s, d) in pairs { if let l = p.blocks(s, d) { throw NestoraError(.locked, "Refused: \(s) touches \(l.src.isEmpty ? "the chosen folder" : l.src + "/"), \(l.reason). Nothing changed.") } }
    }
    private static func makeParents(_ root: String, _ dst: String, _ j: Journal, made: ((String) -> Void)? = nil) throws {
        for p in dst.parentRel.pathPrefixes {
            guard let s = FS.lstat(root + "/" + p) else {
                try j.log("mkdir", ["path": .string(p)])
                try FS.mkdirs(root + "/" + p)
                made?(p)
                continue
            }
            if !s.isDir { throw NestoraError(.safety, "\(p) is not a folder.") }
        }
    }
    private static func move(_ root: String, _ src: String, _ dst: String, _ j: Journal) throws {
        let s = try inside(root, src), d = try inside(root, dst)
        if FS.lexists(d) { throw NestoraError(.safety, "Refusing to overwrite \(dst)") }
        try j.log("move", ["src": .string(src), "dst": .string(dst)])
        try FS.rename(s, d)
    }
    private static func start(_ root: String, mode: String, label: String, ops: Int, extra: JSON = [:], suffix: String = "") throws -> (Journal, String) {
        let s = Journal.newStamp(root), j = try Journal("\(Journal.dir(root))/journal-\(s)\(suffix).jsonl")
        var h: JSON = ["mode": .string(mode), "root": .string(root), "proposal": .string(label), "ops": .int(ops), "time": .string(stamp())]
        for (k, v) in extra.obj { h[k] = v }
        try j.log("header", h)
        return (j, s)
    }
    private static func finish(_ root: String, _ j: Journal, _ body: () throws -> JSON) throws -> String {
        do {
            let stats = try body()
            try j.log("done", stats)
            j.close()
            return j.path
        } catch {
            let cancelled = (error as? NestoraError)?.kind == .cancelled
            try? j.log(cancelled ? "cancelled" : "failed", ["error": .string(describe(error).cprefix(300))])
            j.close()
            _ = try undo(root, journal: j.path)
            throw error
        }
    }
    private static func secureSensitive(_ root: String, _ j: Journal, _ dsts: [String]) throws {
        guard dsts.contains(where: { $0.isUnder(Sensitive.folder) }), let s = FS.lstat(root + "/" + Sensitive.folder), s.isDir else { return }
        let old = s.mode & 0o7777
        if old == 0o700 { return }
        try j.log("chmod", ["path": .string(Sensitive.folder), "old": .int(old), "new": .int(0o700)])
        FS.chmod(root + "/" + Sensitive.folder, 0o700)
    }
    private static func tidyStaging(_ root: String) {
        let d = "\(root)/\(stateDir)/staging"
        for e in FS.list(d) ?? [] where e.isDir && !e.isLink && FS.isEmptyDir(d + "/" + e.name) { rmdir(d + "/" + e.name) }
        if FS.isDir(d), FS.isEmptyDir(d) { rmdir(d) }
    }
    private static func requireSource(_ root: String, _ src: String) throws {
        guard let s = FS.lstat(try inside(root, src)), s.isFile || s.isDir else { throw NestoraError(.changed, "\(src) is missing or is not a regular file or folder. Scan again.") }
    }

    // MARK: tidy: renames in place, in order
    static func sequence(_ root: String, _ pairs: [MovePair], label: String, deletes: [Deletion] = [], op: Operation? = nil) throws -> String {
        for (s, d) in pairs { try requireSource(root, s); _ = try inside(root, d) }
        try guardLocked(root, pairs)
        let keepers = Dictionary(deletes.map { ($0.keeper, $0.keeperSha) }, uniquingKeysWith: { a, _ in a })
        let first = pairs.filter { keepers[$0.src] != nil && $0.src != $0.dst }, rest = pairs.filter { !(keepers[$0.src] != nil && $0.src != $0.dst) }
        let (j, st) = try start(root, mode: "sequence", label: label, ops: pairs.count + deletes.count, extra: deletes.isEmpty ? [:] : ["deletes": .int(deletes.count)])
        op?.begin("Applying", pairs.count + deletes.count)
        return try finish(root, j) {
            var held: [String: String] = [:], done: [MovePair] = []
            for (n, p) in first.enumerated() {
                try op?.check()
                var made: [String] = []
                func dropMade() { for m in made.reversed() where FS.isEmptyDir(root + "/" + m) { rmdir(root + "/" + m) } }
                do {
                    try renameOne(root, j, p, ".nestora-rename-\(st)-k\(n)") { made.append($0) }
                } catch let e as NestoraError where e.kind != .cancelled {
                    dropMade()
                    held[p.src] = "the keeper did not move (\(e.message))"
                    try j.log("group-skip", ["keeper": .string(p.src), "reason": .string(held[p.src]!)])
                    continue
                }
                if (try? Hash.file(root + "/" + p.dst)) != keepers[p.src] {
                    try move(root, p.dst, p.src, j)
                    dropMade()
                    held[p.src] = "the keeper's bytes do not match the plan (keeper moved back)"
                    try j.log("group-skip", ["keeper": .string(p.src), "reason": .string(held[p.src]!)])
                    continue
                }
                done.append(p)
                op?.step(p.dst)
            }
            for (n, p) in rest.enumerated() {
                try op?.check()
                try renameOne(root, j, p, ".nestora-rename-\(st)-\(n)")
                done.append(p)
                op?.step(p.dst)
            }
            try secureSensitive(root, j, done.map(\.dst))
            return deletes.isEmpty ? [:] : try deleteCopies(root, j, deletes, done, st, held, op)
        }
    }
    private static func renameOne(_ root: String, _ j: Journal, _ p: MovePair, _ tmp: String, made: ((String) -> Void)? = nil) throws {
        let caseOnly = p.src.lowercased() == p.dst.lowercased()
        if !caseOnly, FS.lexists(try inside(root, p.dst)) { throw NestoraError(.safety, "Refusing to overwrite \(p.dst)") }
        try makeParents(root, p.dst, j, made: made)
        if p.src.same(p.dst) { return }
        // A change of capitals only goes through a temporary name, because the disk sees both names as one.
        if caseOnly {
            let t = joinPath(p.src.parentRel, tmp)
            try move(root, p.src, t, j)
            try move(root, t, p.dst, j)
        } else { try move(root, p.src, p.dst, j) }
    }
    static func follow(_ rel: String, _ pairs: [MovePair]) -> String {
        var r = rel
        for (s, d) in pairs { if r == s { r = d } else if r.hasPrefix(s + "/") { r = d + String(r.dropFirst(s.count)) } }
        return r
    }
    /// Copy and keeper are hashed again right before; anything that no longer matches is skipped, never removed.
    private static func deleteCopies(_ root: String, _ j: Journal, _ deletes: [Deletion], _ pairs: [MovePair], _ st: String, _ held: [String: String], _ op: Operation?) throws -> JSON {
        let prot = Protector(root)
        var rows: [JSON] = [], trashed = 0, deleted = 0, skipped = 0
        defer { manifest(root, st, rows) }
        for d in deletes {
            try op?.check()
            let rel = follow(d.src, pairs), keeper = follow(d.keeper, pairs), p = try inside(root, rel), k = try inside(root, keeper)
            var row: JSON = ["action": d.trash ? "trash" : "permanent", "path": .string(rel), "size": .int(d.size), "sha256": .string(d.sha256), "keeper": .string(keeper), "location": "", "reason": ""]
            func skip(_ why: String) throws {
                try j.log("delete-skip", ["src": .string(rel), "reason": .string(why)])
                skipped += 1; row["result"] = "skipped"; row["reason"] = .string(why); rows.append(row)
            }
            var why = ""
            if let h = held[d.keeper] { why = "group skipped: \(h)" }
            else if let l = prot.lock(for: rel) { why = "inside a locked \(Lock.labels[l.kind] ?? l.kind) (never deleted)" }
            else if !(FS.lstat(p)?.isFile ?? false) { why = "copy missing or not a regular file" }
            else if !(FS.lstat(k)?.isFile ?? false) { why = "keeper missing" }
            else if FS.lstat(p)!.size != d.size || (try? Hash.file(p)) != d.sha256 { why = "copy changed since the scan" }
            else if (try? Hash.file(k)) != d.sha256 { why = "keeper differs from the copy" }
            else if FS.sameItem(p, k) { why = "copy and keeper are the same file" }
            if !why.isEmpty { try skip(why); continue }
            let fact: JSON = ["src": .string(rel), "size": .int(d.size), "sha256": .string(d.sha256), "keeper": .string(keeper)]
            if d.trash {
                try j.log("trash-intent", ["src": .string(rel)])
                let loc: String
                do { loc = try Trash.send(p, root: root) } catch { try skip("Trash refused: \(describe(error))".cprefix(200)); continue }
                var f = fact; f["location"] = .string(loc)
                try j.log("trash", f)
                trashed += 1; row["result"] = "trashed"; row["location"] = .string(loc); rows.append(row)
            } else {
                try j.log("delete-intent", ["src": .string(rel)])
                guard unlink(p) == 0 else { try skip("could not be removed"); continue }
                try j.log("delete", fact)
                deleted += 1; row["result"] = "deleted"; rows.append(row)
            }
            op?.step(rel)
        }
        return ["trashed": .int(trashed), "deleted": .int(deleted), "skipped": .int(skipped), "groups_skipped": .int(held.count)]
    }
    private static func manifest(_ root: String, _ st: String, _ rows: [JSON]) {
        if rows.isEmpty { return }
        let base = "\(root)/\(stateDir)/identical/deleted-\(st)"
        try? FS.mkdirs(base.parentRel, mode: 0o700)
        try? FS.writePrivate(base + ".json", (["time": .string(stamp()), "rows": .array(rows)] as JSON).pretty)
        let cols = ["result", "action", "path", "size", "sha256", "keeper", "location", "reason"]
        try? FS.writePrivate(base + ".csv", CSV.table(cols, rows))
    }

    // MARK: whole folders and files, two steps through a staging folder
    static func paths(_ root: String, _ pairs: [MovePair], label: String, op: Operation? = nil) throws -> String {
        try guardLocked(root, pairs)
        for (s, _) in pairs { try requireSource(root, s) }
        let moving = Set(pairs.map { $0.src.lowercased() })
        for (_, d) in pairs where FS.lexists(try inside(root, d)) && !moving.contains(d.lowercased()) { throw NestoraError(.safety, "Refusing to overwrite \(d)") }
        return try staged(root, pairs, label: label, op: op, cleanup: false)
    }
    private static func staged(_ root: String, _ pairs: [MovePair], label: String, op: Operation?, cleanup: Bool, check: ((String) throws -> Void)? = nil) throws -> String {
        let (j, st) = try start(root, mode: "in-place", label: label, ops: pairs.count)
        op?.begin("Applying", pairs.count * 2)
        return try finish(root, j) {
            let stage = "\(stateDir)/staging/batch-\(st)"
            try j.log("mkdir", ["path": .string(stage)])
            try FS.mkdirs(root + "/" + stage, mode: 0o700)
            for (n, p) in pairs.enumerated() { try op?.check(); try check?(p.src); try move(root, p.src, "\(stage)/\(n)", j); op?.step(p.src) }
            for (n, p) in pairs.enumerated() {
                try op?.check()
                try makeParents(root, p.dst, j)
                try move(root, "\(stage)/\(n)", p.dst, j)
                op?.step(p.dst)
            }
            if cleanup {
                let old = Set(pairs.flatMap { $0.src.parentRel.pathPrefixes })
                for d in old.sorted(by: { ($1.filter { $0 == "/" }.count, $0) < ($0.filter { $0 == "/" }.count, $1) }) {
                    guard let s = FS.lstat(root + "/" + d), s.isDir, FS.isEmptyDir(root + "/" + d) else { continue }
                    try j.log("rmdir", ["path": .string(d)])
                    rmdir(root + "/" + d)
                }
            }
            rmdir(root + "/" + stage)
            tidyStaging(root)
            try secureSensitive(root, j, pairs.map(\.dst))
            return [:]
        }
    }

    // MARK: reorganisation proposals
    /// Checks a whole proposal against the folder without moving anything.
    public static func check(_ tree: Tree, _ prop: Proposal) throws -> Int { try plan(tree, prop).count }
    static func plan(_ tree: Tree, _ prop: Proposal) throws -> [MovePair] {
        let prot = Protector(tree.root), by = tree.byID
        var out: [MovePair] = []
        for (id, dst) in prop.targets.sorted(by: { cpLess($0.value.lowercased(), $1.value.lowercased()) }) {
            guard let f = by[id] else { continue }
            guard let clean = Names.safeRelative(dst) else { throw NestoraError(.safety, "Unsafe target: \(dst)") }
            if f.rel != clean, prot.blocks(f.rel, clean, isDir: false) != nil { continue }
            out.append((f.rel, clean))
        }
        if Set(out.map { $0.dst.lowercased() }).count != out.count { throw NestoraError(.safety, "Two files share one target. Resolve collisions first.") }
        return out
    }
    public static func applyWithConflictPolicy(_ rootIn: String, _ pairs: [MovePair], policy: ConflictPolicy, label: String, op: Operation? = nil) throws -> (journal: String, resolution: ConflictResolution) {
        let root = FS.resolve(rootIn)
        let resolved = ConflictResolver.resolve(root: root, pairs: pairs, policy: policy)
        if !resolved.prompts.isEmpty {
            let first = resolved.prompts[0]
            throw NestoraError(.safety, "Refusing to overwrite \(first.dst) (conflict policy: prompt)")
        }
        let allMoves = resolved.superseded + resolved.pairs
        if allMoves.isEmpty {
            let (j, _) = try start(root, mode: "in-place", label: label, ops: 0, extra: ["conflict_policy": .string(policy.rawValue), "skipped": .int(resolved.skipped.count)])
            return (try finish(root, j) { ["skipped": .int(resolved.skipped.count)] }, resolved)
        }
        try guardLocked(root, allMoves)
        for (s, _) in allMoves { try requireSource(root, s) }
        let journal = try staged(root, allMoves, label: label, op: op, cleanup: true)
        return (journal, resolved)
    }

    static func inPlace(_ tree: Tree, _ prop: Proposal, conflictPolicy: ConflictPolicy = .prompt, op: Operation? = nil) throws -> String {
        let root = tree.root, rawOps = try plan(tree, prop).filter { $0.src != $0.dst }
        let resolved = ConflictResolver.resolve(root: root, pairs: rawOps, policy: conflictPolicy)
        if !resolved.prompts.isEmpty {
            throw NestoraError(.safety, "Refusing to overwrite \(resolved.prompts[0].dst)")
        }
        let ops = resolved.superseded + resolved.pairs
        let by = Dictionary(tree.files.map { ($0.rel, $0) }, uniquingKeysWith: { a, _ in a })
        let check: (String) throws -> Void = { rel in
            guard let s = FS.lstat(try inside(root, rel)) else { throw NestoraError(.changed, "Source vanished since the scan: \(rel). Scan again.") }
            guard s.isFile else { throw NestoraError(.changed, "\(rel) is no longer a regular file. Scan again.") }
            if let f = by[rel] {
                guard s.size == f.size, f.mtimeNs == 0 || s.mtimeNs == f.mtimeNs else { throw NestoraError(.changed, "\(rel) was modified since the scan. Scan again.") }
            }
        }
        for o in ops { try check(o.src) }
        let moving = Set(ops.map { $0.src.lowercased() })
        for o in ops where try !moving.contains(o.dst.lowercased()) && FS.lexists(inside(root, o.dst)) { throw NestoraError(.safety, "Refusing to overwrite \(o.dst)") }
        return try staged(root, ops, label: prop.label, op: op, cleanup: true, check: check)
    }
    static func copy(_ root: String, _ pairs: [MovePair], dest destIn: String, label: String, op: Operation? = nil) throws -> String {
        let dest = FS.resolve(destIn)
        if dest.isUnder(root) || root.isUnder(dest) { throw NestoraError(.safety, "The copy destination must be outside the scanned folder.") }
        if FS.lexists(dest), !FS.isEmptyDir(dest) { throw NestoraError(.safety, "\(dest) is not empty. Choose a new or empty folder.") }
        var need = 0
        for (s, _) in pairs { let p = try inside(root, s); try requireSource(root, s); need += FS.isDir(p) ? Projects.digest(p).size : FS.lstat(p)!.size }
        var probe = dest
        while !FS.exists(probe), probe != "/" { probe = probe.parentRel.isEmpty ? "/" : probe.parentRel }
        if let free = (try? FileManager.default.attributesOfFileSystem(forPath: probe))?[.systemFreeSize] as? NSNumber, need > free.intValue {
            throw NestoraError(.safety, "Not enough free space: \(formatBytes(need)) needed, \(formatBytes(free.intValue)) free.")
        }
        let created = !FS.exists(dest)
        let (j, _) = try start(root, mode: "copy", label: label, ops: pairs.count, extra: ["dest": .string(dest), "created": .bool(created)], suffix: "-copy")
        op?.begin("Copying", pairs.count)
        return try finish(root, j) {
            try FS.mkdirs(dest)
            for (s, d) in pairs {
                try op?.check()
                let from = try inside(root, s), to = try inside(dest, d)
                try copyItem(from, to, d, j, src: s)
                op?.step(d)
            }
            try secureCopy(dest, pairs.map(\.dst))
            return [:]
        }
    }
    private static func secureCopy(_ dest: String, _ dsts: [String]) throws {
        if dsts.contains(where: { $0.isUnder(Sensitive.folder) }) { FS.chmod(dest + "/" + Sensitive.folder, 0o700) }
    }
    private static func copyItem(_ from: String, _ to: String, _ rel: String, _ j: Journal, src: String) throws {
        if FS.lexists(to) { throw NestoraError(.safety, "Refusing to overwrite \(rel)") }
        guard let s = FS.lstat(from) else { throw NestoraError(.changed, "\(src) is missing. Scan again.") }
        if s.isDir {
            try FS.mkdirs(to)
            for e in FS.list(from) ?? [] { try copyItem(from + "/" + e.name, to + "/" + e.name, rel + "/" + e.name, j, src: src) }
            return
        }
        if !s.isFile && !s.isLink { return }
        try FS.mkdirs(to.parentRel)
        try j.log("copy", ["src": .string(src), "dst": .string(rel), "size": .int(s.size)])
        do { try FS.copy(from, to) } catch {
            if FS.lexists(to) { unlink(to) }
            throw NestoraError(.safety, "Copying \(src) failed: \(describe(error)) The partial copy was removed.")
        }
    }
    static func copyTree(_ tree: Tree, _ prop: Proposal, dest: String, op: Operation? = nil) throws -> String {
        try copy(tree.root, try plan(tree, prop), dest: dest, label: prop.label, op: op)
    }

    // MARK: undo, recover, history
    public static func incomplete(_ root: String) -> [String] {
        Journal.list(root).filter { !$0.hasSuffix(".undone.jsonl") && !["done", "failed", "cancelled"].contains(Journal.entries($0).last?["kind"].text ?? "") }
    }
    public static func recover(_ root: String) throws -> [String] {
        let r = FS.resolve(root)
        return try incomplete(r).reversed().map { "\($0.baseName): \(try undo(r, journal: $0))" }
    }
    public static func history(_ rootIn: String) -> [HistoryEntry] {
        Journal.list(FS.resolve(rootIn)).reversed().map { p in
            let e = Journal.entries(p), h = e.first ?? [:], last = e.last ?? [:]
            return HistoryEntry(id: p, time: h["time"].text, mode: h["mode"].text, label: h["proposal"].text, count: h["ops"].int ?? 0,
                                undone: p.hasSuffix(".undone.jsonl"), complete: last["kind"].text == "done", dest: h["dest"].text,
                                moved: e.filter { $0["kind"].text == "move" || $0["kind"].text == "copy" }.count,
                                trashed: last["trashed"].int ?? 0, deleted: last["deleted"].int ?? 0, skipped: last["skipped"].int ?? 0)
        }
    }
    @discardableResult
    public static func undo(_ rootIn: String, journal: String? = nil) throws -> String {
        let root = FS.resolve(rootIn)
        guard let path = journal ?? Journal.list(root).last(where: { !$0.hasSuffix(".undone.jsonl") }) else { throw NestoraError(.missing, "Nothing to undo.") }
        if path.hasSuffix(".undone.jsonl") { throw NestoraError(.invalid, "This change was already undone.") }
        let entries = Journal.entries(path), head = entries.first?["kind"].text == "header" ? entries[0] : [:]
        var problems: [String] = [], summary = ""
        if head["mode"].text == "copy" {
            let dest = head["dest"].text
            var removed = 0
            for e in entries.reversed() where e["kind"].text == "copy" {
                let p = try inside(dest, e["dst"].text)
                guard let s = FS.lstat(p) else { continue }
                if (s.isFile && s.size == (e["size"].int ?? s.size)) || s.isLink { unlink(p); removed += 1 } else { problems.append("kept changed copy \(e["dst"].text)") }
            }
            func prune(_ d: String) {
                for e in FS.list(d) ?? [] where e.isDir && !e.isLink { prune(d + "/" + e.name) }
                if FS.isEmptyDir(d), d != dest || head["created"].flag ?? true { rmdir(d) }
            }
            if FS.isDir(dest) { prune(dest) }
            summary = "Removed \(removed) copied files from \(dest)."
        } else {
            var reverted = 0, restored = 0, emptied = 0, unknown = 0, impossible = 0
            for e in entries.reversed() {
                switch e["kind"].text {
                case "move":
                    let s = try inside(root, e["dst"].text), d = try inside(root, e["src"].text)
                    if !FS.lexists(s) { if !FS.lexists(d) { problems.append("missing \(e["dst"].text)") }; continue }
                    if FS.lexists(d) { problems.append("occupied \(e["src"].text)"); continue }
                    try FS.mkdirs(d.parentRel)
                    try FS.rename(s, d)
                    reverted += 1
                case "trash":
                    if e["location"].text.isEmpty { unknown += 1; continue }
                    do { try Trash.restore(e["location"].text, try inside(root, e["src"].text)); restored += 1 }
                    catch let x as NestoraError where x.kind == .missing { emptied += 1 }
                    catch { problems.append("occupied \(e["src"].text)") }
                case "delete": impossible += 1
                case "chmod":
                    let p = try inside(root, e["path"].text)
                    if let s = FS.lstat(p), s.isDir { FS.chmod(p, e["old"].int ?? 0o755) }
                case "mkdir":
                    let p = try inside(root, e["path"].text)
                    if let s = FS.lstat(p), s.isDir, FS.isEmptyDir(p) { rmdir(p) }
                case "rmdir": try FS.mkdirs(try inside(root, e["path"].text))
                default: break
                }
            }
            tidyStaging(root)
            summary = "Reverted \(reverted) moves (\(head["mode"].text == "in-place" ? reverted / 2 : reverted) files)."
            if restored + emptied > 0 { summary += " Restored \(restored) identical copies from the Trash." }
            if emptied > 0 { summary += " \(emptied) were already emptied from the Trash and cannot be restored." }
            if unknown > 0 { summary += " \(unknown) are in the Trash at a place macOS did not report: use Put Back in the Finder." }
            if impossible > 0 { summary += " UNDO IMPOSSIBLE for \(impossible) permanently deleted identical copies; the kept copies still hold the same bytes." }
        }
        try FS.rename(path, path.removingSuffix(".jsonl") + ".undone.jsonl")
        if !problems.isEmpty { summary += " Problems: " + problems.prefix(10).joined(separator: "; ") }
        return summary
    }
}

enum CSV {
    static func cell(_ s: String) -> String { s.contains { ",\"\r\n".contains($0) } ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
    static func table(_ cols: [String], _ rows: [JSON]) -> String {
        ([cols.map(cell)] + rows.map { r in cols.map { c in
            switch r[c] { case .string(let s): return cell(s); case .bool(let b): return b ? "True" : "False"; case .null: return ""; default: return r[c].canonical }
        } }).map { $0.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
