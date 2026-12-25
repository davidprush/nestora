// A reviewed plan: what would change, what was accepted, and the hash that ties an apply to exactly that plan.
import Foundation

public struct PlanItem: Identifiable, Equatable {
    public enum Status: String, CaseIterable, Sendable { case pending, accepted, rejected }
    public var id = "", src = "", sha256 = "", size = 0, ext = "", oldName = "", para = "", subfolder = "", name = ""
    public var confPara = 0.0, confSubfolder = 0.0, confName = 0.0, whyPara = "", whySubfolder = "", whyName = ""
    public var source = "rules", status = Status.pending, edited = false, cluster = "", dest = ""
    public var kind = "file", unitKind = "", files = 0, markers: [String] = [], change = "", action = "", keeper = "", group = "", sensitive = "", rule = ""
    public var isUnit: Bool { kind == "unit" }
    public var isDir: Bool { kind == "dir" || kind == "unit" }
    public var deletes: Bool { action == "trash" || action == "delete" }
    public var folder: String { joinPath(para, subfolder) }
    public var target: String { joinPath(folder, name) }
    public var confidence: Double { min(confPara, subfolder.isEmpty ? 1 : confSubfolder, confName) }
    init() {}
    var json: JSON {
        ["id": .string(id), "src": .string(src), "sha256": .string(sha256), "size": .int(size), "ext": .string(ext), "old_name": .string(oldName), "para": .string(para),
         "subfolder": .string(subfolder), "name": .string(name), "conf_para": .double(confPara), "conf_subfolder": .double(confSubfolder), "conf_name": .double(confName),
         "why_para": .string(whyPara), "why_subfolder": .string(whySubfolder), "why_name": .string(whyName), "source": .string(source), "status": .string(status.rawValue),
         "edited": .bool(edited), "cluster": .string(cluster), "dest": .string(dest), "kind": .string(kind), "unit_kind": .string(unitKind), "files": .int(files),
         "markers": .strs(markers), "change": .string(change), "action": .string(action), "keeper": .string(keeper), "group": .string(group), "sensitive": .string(sensitive), "rule": .string(rule)]
    }
    init(json j: JSON) {
        id = j["id"].text; src = j["src"].text; sha256 = j["sha256"].text; size = j["size"].int ?? 0; ext = j["ext"].text; oldName = j["old_name"].text
        para = j["para"].text; subfolder = j["subfolder"].text; name = j["name"].text
        confPara = j["conf_para"].num ?? 0; confSubfolder = j["conf_subfolder"].num ?? 0; confName = j["conf_name"].num ?? 0
        whyPara = j["why_para"].text; whySubfolder = j["why_subfolder"].text; whyName = j["why_name"].text; source = j["source"].str ?? "rules"
        status = Status(rawValue: j["status"].text) ?? .pending; edited = j["edited"].flag ?? false; cluster = j["cluster"].text; dest = j["dest"].text
        kind = j["kind"].str ?? "file"; unitKind = j["unit_kind"].text; files = j["files"].int ?? 0; markers = j["markers"].strings; change = j["change"].text
        action = j["action"].text; keeper = j["keeper"].text; group = j["group"].text; sensitive = j["sensitive"].text; rule = j["rule"].text
    }
}

public final class ReviewPlan {
    public var root: String, targets: ParaTargets, threshold = 0.7, items: [PlanItem] = [], skipped: [JSON] = [], models: JSON = [:], passes: [String: String] = [:]
    public var stats: JSON = [:], created = stamp(), hash = "", warnings: [String] = [], mode = "para", report: JSON = [:], identical = "", method = ""
    init(root: String, targets: ParaTargets) { self.root = root; self.targets = targets }
    public var isTidy: Bool { mode == "tidy" }
    public static func path(_ root: String) -> String { "\(FS.resolve(root))/\(stateDir)/review/plan.json" }

    // MARK: rules for names and places
    func destination(_ it: PlanItem, _ folder: String? = nil, _ sub: String? = nil) throws -> (String, String) {
        let folder = folder ?? it.para, sub = sub ?? it.subfolder
        if !isTidy { return try Para.validate(targets, folder, sub) }
        let f = folder.replacingOccurrences(of: "\\", with: "/").split(separator: "/").joined(separator: "/")
        if !sub.isEmpty { throw NestoraError(.invalid, "Tidy keeps your folders: choose one of the existing folders (no new subfolders).") }
        if !targets.buckets.contains(f) { throw NestoraError(.invalid, "'\(f.isEmpty ? "(top level)" : f)' is not an existing folder of this tidy scan.") }
        return (f, "")
    }
    func nameProblems(_ it: PlanItem, _ name: String) -> [String] {
        if !it.sensitive.isEmpty, name.same(it.oldName), !name.contains("/"), name != ".", name != ".." { return [] }
        if isTidy { return TidyNames.problems(name, ext: it.ext, isDir: it.kind == "dir") }
        var o = Para.nameIssues(name, ext: it.ext)
        if !it.isUnit, TidyNames.leadingDate(it.ext.isEmpty ? name : TidyNames.splitExt(name).stem) != nil { o.append(TidyNames.leadingDateRule) }
        return o
    }
    public func problems(_ it: PlanItem) -> [String] {
        if it.status == .rejected || it.deletes { return [] }
        var o: [String] = []
        do { _ = try destination(it) } catch { o.append("destination: \(describe(error))") }
        return o + nameProblems(it, it.name).map { "name: \($0)" }
    }
    public func label(_ it: PlanItem) -> String {
        if it.isUnit { return "project folder" }
        if !isTidy { return it.sensitive.isEmpty ? "PARA move" : "sensitive move" }
        return ["rename": "rename", "folder": "folder rename", "identical": "identical copy", "duplicate": "identical copy", "stray": "stray move", "sensitive": "sensitive move"][it.change] ?? (it.change.isEmpty ? "move" : it.change)
    }

    // MARK: decisions
    public func index(_ id: String) throws -> Int {
        guard let i = items.firstIndex(where: { $0.id == id }) else { throw NestoraError(.missing, "No plan item '\(id)'.") }
        return i
    }
    private func changed() { hash = ""; for i in items.indices { items[i].dest = "" } }
    public func set(_ id: String, _ s: PlanItem.Status) throws { items[try index(id)].status = s; changed() }
    public func edit(_ id: String, para: String? = nil, subfolder: String? = nil, name: String? = nil) throws {
        let i = try index(id)
        var it = items[i]
        if it.deletes { throw NestoraError(.invalid, "An identical copy that is removed has no destination to edit: reject it to keep it, or choose another keeper.") }
        if isTidy, it.kind == "dir", let p = para, p != it.para { throw NestoraError(.invalid, "A folder is renamed in place; only its name can change.") }
        let (b, s) = try destination(it, para, subfolder), n = name?.trimmed ?? it.name
        let bad = nameProblems(it, n)
        if !bad.isEmpty { throw NestoraError(.invalid, "Name '\(n)': \(bad.joined(separator: "; ")).") }
        (it.para, it.subfolder, it.name) = (b, s, n)
        it.edited = true; it.status = .accepted
        if it.source != "user-rule" { it.source = "user" }
        items[i] = it
        changed()
    }
    public func moveDateToEnd(_ id: String) throws {
        let it = items[try index(id)], n = TidyNames.moveDateToEnd(it.name, isDir: it.kind == "dir")
        if n.same(it.name) { throw NestoraError(.invalid, "This name does not start with a date.") }
        try edit(id, name: n)
    }
    @discardableResult
    public func acceptAll(min: Double? = nil, inbox: Bool = true, where f: (PlanItem) -> Bool = { _ in true }) -> Int {
        var n = 0
        for i in items.indices where items[i].status == .pending && f(items[i]) {
            if let m = min, items[i].confidence < m { continue }
            if !inbox, !isTidy, items[i].para == targets.inbox { continue }
            items[i].status = .accepted; n += 1
        }
        if n > 0 { changed() }
        return n
    }
    public func resetAll() { if items.contains(where: { $0.status != .pending }) { for i in items.indices { items[i].status = .pending }; changed() } }
    public func count(_ s: PlanItem.Status) -> Int { items.reduce(0) { $0 + ($1.status == s ? 1 : 0) } }
    /// Chooses the next member of an identical group as the one to keep.
    @discardableResult
    public func nextKeeper(_ id: String, choose: String? = nil) throws -> String {
        let it = items[try index(id)]
        var groups = report["identical"]["groups"].arr
        guard it.change == "identical", let g = groups.firstIndex(where: { $0["id"].text == it.group }) else { throw NestoraError(.invalid, "Only an identical-files row has a keeper to change.") }
        let project = groups[g]["project"].strings, allowed = pySorted(project.isEmpty ? groups[g]["members"].strings : project), old = groups[g]["keeper"].text
        if allowed.count < 2 { throw NestoraError(.invalid, "No other copy can be the keeper here (copies inside project folders never move).") }
        if let c = choose, !allowed.contains(c) { throw NestoraError(.invalid, "\(c) is not one of the copies that can stay.") }
        let new = choose ?? (allowed.firstIndex(of: old).map { allowed[($0 + 1) % allowed.count] } ?? allowed[0])
        if new == old { return old }
        let dup = report["identical"]["folder"].str ?? "_Duplicates"
        if let s = items.firstIndex(where: { $0.group == it.group && $0.change == "identical" && $0.src == new }), !project.contains(old) {
            var x = items[s]
            if x.action.isEmpty { x.para = joinPath(dup, old.parentRel); if !targets.buckets.contains(x.para) { targets.buckets.append(x.para) } }
            x.src = old; x.oldName = old.baseName; x.name = old.baseName; x.ext = TidyNames.splitExt(old.baseName).ext; x.status = .pending; x.edited = true
            items[s] = x
            let keepID = x.id
            items.removeAll { $0.src == old && $0.id != keepID }
        }
        groups[g]["keeper"] = .string(new); groups[g]["reason"] = "chosen by you"
        var ident = report["identical"]; ident["groups"] = .array(groups); report["identical"] = ident
        for i in items.indices where items[i].group == it.group && items[i].change == "identical" {
            items[i].keeper = new
            items[i].whyName = "identical (SHA-256) to \(new); keeper: chosen by you"
            items[i].whyPara = items[i].whyName + (items[i].action == "trash" ? "; sent to the Trash (restorable)" : items[i].action == "delete" ? "; PERMANENTLY deleted (no undo)" : "; moved into \(dup)")
        }
        changed()
        return new
    }

    // MARK: hash
    /// Fixes the destination of every accepted item, avoiding names already on disk, then hashes the plan.
    @discardableResult
    public func finalize() throws -> String {
        let units = Set(items.filter(\.isUnit).map(\.src))
        let moving = Set(items.filter { $0.status == .accepted }.map(\.src)), movingLow = isTidy ? Set(moving.map { $0.lowercased() }) : []
        var taken = Set<String>()
        try FS.walk(root) { dir, dirs, files in
            var keep: [String] = []
            for d in dirs {
                let r = joinPath(dir, d)
                if units.contains(r) { if !moving.contains(r) { taken.insert(r.lowercased()) }; continue }
                if d == stateDir { continue }
                keep.append(d)
                if !movingLow.contains(r.lowercased()) { taken.insert(r.lowercased()) }
            }
            for f in files { let r = joinPath(dir, f); if !moving.contains(r) { taken.insert(r.lowercased()) } }
            dirs = keep
        }
        for i in items.indices { items[i].dest = "" }
        let unitDirs = units.map { $0.lowercased() + "/" }
        let order = items.indices.filter { items[$0].status == .accepted }.sorted {
            let a = items[$0], b = items[$1], x = a.target.lowercased(), y = b.target.lowercased()
            return x == y ? cpLess(a.src, b.src) : cpLess(x, y)
        }
        for i in order where !items[i].deletes {
            let it = items[i]
            func problem(_ r: String) -> NestoraError { NestoraError(.invalid, "Row \(i + 1) of \(items.count) (\(label(it)), item \(it.id)): \(r).") }
            do { _ = try destination(it) } catch { throw problem("destination: \(describe(error).rstrip("."))") }
            if unitDirs.contains(where: { (it.folder + "/").lowercased().hasPrefix($0) }) { throw problem("its folder lies inside a project folder; project folders are never split") }
            let bad = nameProblems(it, it.name)
            if !bad.isEmpty { throw problem("name: \(bad.joined(separator: "; "))") }
            let (stem, ext) = it.kind == "dir" ? (it.name, "") : TidyNames.splitExt(it.name)
            var c = it.target, k = 2
            while taken.contains(c.lowercased()) { c = joinPath(it.folder, "\(stem)-\(k)" + (ext.isEmpty ? "" : "." + ext)); k += 1 }
            taken.insert(c.lowercased())
            items[i].dest = c
        }
        hash = computeHash()
        return hash
    }
    func canonical() -> String {
        let rows: [JSON] = items.filter { $0.status == .accepted }.sorted { cpLess($0.src, $1.src) }.map { i in
            var r: JSON = ["src": .string(i.src), "sha256": .string(i.sha256), "size": .int(i.size), "dest": .string(i.dest), "old_name": .string(i.oldName), "para": .string(i.para), "subfolder": .string(i.subfolder), "name": .string(i.name)]
            if i.kind != "file" { r["kind"] = .string(i.kind) }
            for (k, v) in [("action", i.action), ("keeper", i.keeper), ("sensitive", i.sensitive)] where !v.isEmpty { r[k] = .string(v) }
            return r
        }
        var b: JSON = ["version": 1, "root": .string(root), "threshold": .double(threshold), "targets": .string(targets.fingerprint), "accepted": .array(rows)]
        if isTidy { b["mode"] = "tidy" }
        if !identical.isEmpty { b["identical"] = .string(identical) }
        return b.canonical
    }
    public func computeHash() -> String { Hash.sha256(canonical()) }

    // MARK: file
    public var json: JSON {
        var j: JSON = ["version": 1, "root": .string(root), "created": .string(created), "threshold": .double(threshold), "targets": targets.json, "models": models,
                       "passes": .object(passes.mapValues { .string($0) }), "stats": stats, "skipped": .array(skipped), "items": .array(items.map(\.json)), "hash": .string(hash),
                       "warnings": .strs(warnings), "mode": .string(mode), "report": report, "identical": .string(identical)]
        if !method.isEmpty { j["method"] = .string(method) }
        return j
    }
    public convenience init(json j: JSON) {
        self.init(root: j["root"].text, targets: ParaTargets(json: j["targets"]))
        threshold = j["threshold"].num ?? 0.7; items = j["items"].arr.map(PlanItem.init(json:)); skipped = j["skipped"].arr; models = j["models"]
        passes = j["passes"].obj.compactMapValues(\.str); stats = j["stats"]; created = j["created"].text; hash = j["hash"].text; warnings = j["warnings"].strings
        mode = j["mode"].str ?? "para"; report = j["report"].isObject ? j["report"] : [:]; identical = j["identical"].text; method = j["method"].text
    }
    public func save(_ path: String? = nil) throws {
        let p = path ?? ReviewPlan.path(root)
        try FS.mkdirs(p.parentRel, mode: 0o700)
        FS.chmod(p.parentRel, 0o700)
        try FS.writePrivate(p, json.pretty)
    }
    public static func load(_ pathOrRoot: String) throws -> ReviewPlan {
        let p = FS.isDir(pathOrRoot) ? path(pathOrRoot) : pathOrRoot
        guard let j = JSON.load(p), j.isObject else { throw NestoraError(.missing, "No reviewed plan here yet. Scan the folder first.") }
        return ReviewPlan(json: j)
    }

    // MARK: verify, dry run, apply
    /// Checks the approved hash, the plan's own integrity, every lock and every source file. Changes nothing.
    @discardableResult
    public func verify(_ approved: String, sources: Bool = true) throws -> [PlanItem] {
        func no(_ m: String) -> NestoraError { NestoraError(.mismatch, m) }
        func stale(_ i: PlanItem, _ m: String) -> NestoraError { NestoraError(.changed, "Item \(i.id): \(m) Undo the last apply, or scan again.") }
        if hash.isEmpty { throw no("The plan is not finished. Finish the review first.") }
        let now = computeHash()
        if now != hash { throw no("The plan file changed after review (its content no longer matches its hash). Review it again.") }
        let want = approved.trimmed.lowercased()
        if want.count != 64 || want != now { throw no("Plan hash mismatch: approved \(want.isEmpty ? "(none)" : want.cprefix(16))…, plan is \(now.cprefix(16))…. Only the exact reviewed plan is applied.") }
        let acc = items.filter { $0.status == .accepted }, prot = Protector(root)
        for i in acc { if let l = prot.blocks(i.src, i.deletes || i.dest.isEmpty ? nil : i.dest, isDir: i.isDir) { throw no("Item \(i.id) touches \(l.src.isEmpty ? "the chosen folder" : l.src + "/"), \(l.reason). Locked items are never applied.") } }
        if method == "rules-first", acc.contains(where: { $0.action == "delete" }) { throw no("A rules-first plan never deletes permanently.") }
        let units = items.filter(\.isUnit), unitDirs = units.map { $0.src.lowercased() + "/" }
        let projects = unitDirs + report["identical"]["projects"].strings.map { $0.lowercased() + "/" }
        let srcs = Set(acc.map { $0.src.lowercased() }), leaving = Set(acc.filter { $0.change == "identical" }.map(\.src))
        let sens = Set(report["sensitive"]["files"].strings + items.filter { !$0.sensitive.isEmpty }.map(\.src))
        var dests = Set<String>()
        for i in acc {
            let low = i.src.lowercased(), inProject = projects.contains { low.hasPrefix($0) }
            if isTidy {
                if i.deletes, sens.contains(i.src) || !i.sensitive.isEmpty { throw no("Item \(i.id): a sensitive file (or a copy of one) is never deleted.") }
                if !i.sensitive.isEmpty, inProject { throw no("Item \(i.id): files inside project folders are never moved.") }
                if i.change == "identical" {
                    if i.action != ["trash": "trash", "permanent": "delete"][identical] ?? "" { throw no("Item \(i.id): its identical-files action does not match the plan's mode.") }
                    if i.keeper.isEmpty || Names.safeRelative(i.keeper) != i.keeper || leaving.contains(i.keeper) { throw no("Item \(i.id): its keeper is missing or leaves too; one copy must always stay.") }
                    if inProject { throw no("Item \(i.id): files inside project folders are never moved or deleted.") }
                }
            } else if i.deletes { throw no("Item \(i.id): this plan never deletes.") }
            guard Names.safeRelative(i.src) == i.src, i.deletes ? i.dest.isEmpty : !i.dest.isEmpty && Names.safeRelative(i.dest) == i.dest else { throw no("Unsafe path in plan item \(i.id).") }
            if !i.deletes {
                do { _ = try destination(i) } catch { throw no("Item \(i.id): \(describe(error))") }
                if i.dest.parentRel != i.folder || !nameProblems(i, i.dest.baseName).isEmpty { throw no("Destination of item \(i.id) is outside its folder or has an invalid name.") }
                if i.kind == "dir", i.src.parentRel != i.folder { throw no("Folder item \(i.id) may only be renamed in place.") }
                let d = i.dest.lowercased()
                for u in units where u.id != i.id && (d + "/").hasPrefix(u.src.lowercased() + "/") { throw no("Item \(i.id) would land inside a project folder; project folders are never split.") }
                if i.isUnit, d != low, (d + "/").hasPrefix(low + "/") { throw no("Project folder \(i.id) cannot move inside itself.") }
                if dests.contains(d) || (isTidy && srcs.contains(d) && d != low) { throw no("Two plan items share one destination.") }
                dests.insert(d)
            }
            if !sources { continue }
            let p = try Apply.inside(root, i.src)
            guard let s = FS.lstat(p) else { throw stale(i, "the source is missing.") }
            if i.isDir {
                if !s.isDir { throw stale(i, "the folder is missing.") }
                if Projects.digest(p).sha != i.sha256 { throw stale(i, "something inside the folder changed since the scan.") }
            } else {
                if !s.isFile { throw stale(i, "the source is no longer a regular file.") }
                if s.size != i.size || (try? Hash.file(p)) != i.sha256 { throw stale(i, "the file changed since the scan.") }
            }
        }
        return acc
    }
    public struct DryRun { public var checked = 0, renames = 0, moves = 0, duplicates = 0, sensitive = 0, projects = 0, trash = 0, delete = 0, lines: [String] = [] }
    public func dryRun(_ approved: String) throws -> DryRun {
        let acc = try verify(approved)
        var r = DryRun()
        r.checked = acc.count
        for i in acc {
            if i.action == "trash" { r.trash += 1 } else if i.action == "delete" { r.delete += 1 } else if !i.sensitive.isEmpty { r.sensitive += 1 }
            else if i.change == "identical" || i.change == "duplicate" { r.duplicates += 1 } else if i.isUnit { r.projects += 1 }
            else if isTidy, i.change != "stray", i.folder == i.src.parentRel { r.renames += 1 } else { r.moves += 1 }
        }
        let by = Dictionary(acc.map { ($0.src, $0) }, uniquingKeysWith: { a, _ in a })
        r.lines = acc.filter(\.deletes).sorted { cpLess($0.src.lowercased(), $1.src.lowercased()) }.map { "[\($0.action == "trash" ? "TRASH" : "PERMANENT DELETE")] \($0.src)  (identical to \($0.keeper))" }
            + pairs(acc).map { "\(by[$0.src]?.isDir == true ? "[folder] " : "")\($0.src) -> \($0.dst)" }
        return r
    }
    /// Every regular file below the folder, apart from Nestora's own records. Links are not followed or copied.
    static func allFiles(_ root: String) -> [String] {
        var out: [String] = []
        func walk(_ rel: String) {
            for e in FS.list(rel.isEmpty ? root : root + "/" + rel) ?? [] {
                let r = joinPath(rel, e.name)
                if r == stateDir { continue }
                guard let s = FS.lstat(root + "/" + r) else { continue }
                if s.isDir { walk(r) } else if s.isFile { out.append(r) }
            }
        }
        walk("")
        return pySorted(out)
    }
    func pairs(_ acc: [PlanItem]) -> [MovePair] {
        let m = acc.filter { !$0.deletes }, depth: (PlanItem) -> Int = { $0.src.filter { $0 == "/" }.count }
        if !isTidy { return m.sorted { cpLess($0.dest.lowercased(), $1.dest.lowercased()) }.map { ($0.src, $0.dest) } }
        let files = m.filter { $0.kind != "dir" }.sorted { cpLess($0.src.lowercased(), $1.src.lowercased()) }
        let dirs = m.filter { $0.kind == "dir" }.sorted { depth($0) == depth($1) ? cpLess($0.src.lowercased(), $1.src.lowercased()) : depth($0) > depth($1) }
        return (files + dirs).map { ($0.src, $0.dest) }
    }
    public var permanentCount: Int { items.filter { $0.status == .accepted && $0.action == "delete" }.count }
    public var confirmText: String { Identical.confirmText(permanentCount) }
    /// Applies the exact reviewed plan. A permanent delete is refused unless the typed phrase matches.
    @discardableResult
    public func apply(_ approved: String, copyTo dest: String? = nil, confirm: String? = nil, op: Operation? = nil) throws -> String {
        let acc = try verify(approved)
        if acc.isEmpty { throw NestoraError(.invalid, "The reviewed plan accepts nothing; there is nothing to apply.") }
        let lab = "reviewed plan \(hash.cprefix(12))"
        if isTidy {
            if let d = dest {   // the whole folder is built elsewhere with the accepted changes; the original is only read
                if acc.contains(where: \.deletes) { throw NestoraError(.invalid, "A plan that moves copies to Trash or deletes them works in the folder itself. Use _Duplicates to build a separate copy.") }
                let moves = pairs(acc)
                return try Apply.copy(root, ReviewPlan.allFiles(root).map { ($0, Apply.follow($0, moves)) }, dest: d, label: lab, op: op)
            }
            if permanentCount > 0, confirm?.trimmed != confirmText { throw NestoraError(.approval, "Permanent delete needs the typed phrase exactly: \(confirmText). Nothing changed.") }
            let by = Dictionary(items.map { ($0.src, $0) }, uniquingKeysWith: { a, _ in a })
            let dels = acc.filter(\.deletes).sorted { cpLess($0.src.lowercased(), $1.src.lowercased()) }.map { i in
                Deletion(src: i.src, size: i.size, sha256: i.sha256, keeper: i.keeper, trash: i.action == "trash", keeperSha: by[i.keeper].map(\.sha256).flatMap { $0.isEmpty ? nil : $0 } ?? i.sha256)
            }
            let j = try Apply.sequence(root, pairs(acc), label: "tidy \(lab)", deletes: dels, op: op)
            if let part = report["partition"].str { Partition.applied(root, part, hash, j.baseName) }
            return j
        }
        if let d = dest { return try Apply.copy(root, pairs(acc), dest: d, label: lab, op: op) }
        return try Apply.paths(root, pairs(acc), label: lab, op: op)
    }

    // MARK: summaries and learning
    public var lines: [String] {
        let ch = Counter(items.map(\.change)), t = report["identical"]["totals"], s = report["sensitive"]
        var o = warnings.map { "WARNING: \($0)" }
        let c = "pending \(count(.pending)) · accepted \(count(.accepted)) · rejected \(count(.rejected))"
        if isTidy {
            o += ["tidy · \(stats["files"].int ?? 0) files · \(stats["dirs"].int ?? 0) folders scanned · \(stats["good_names"].int ?? 0) good names left as they are",
                  "proposals \(items.count) (\(c)): rename \(ch["rename"]) files · rename \(ch["folder"]) folders · identical copies \(ch["identical"]) · stray \(ch["stray"])",
                  identical.isEmpty ? "identical files: off" : "identical files: \(t["groups"].int ?? 0) groups · \(t["extras"].int ?? 0) extra copies · \(formatBytes(t["bytes"].int ?? 0)) reclaimable · \(identical)",
                  s.isObject ? "sensitive files: \(items.filter { !$0.sensitive.isEmpty }.count) → \(Sensitive.folder) (undoable, never deleted) · weak matches listed only \(s["weak_files"].arr.count)" : "sensitive files: off",
                  "listed only: names to fix by hand \(report["unfixable"].arr.count) · name taken \(report["name_taken"].arr.count) · junk \(report["junk"].arr.count) · empty folders \(report["empty"].arr.count)"]
        } else {
            o += ["files \(items.count) (\(c)) · to the Inbox \(items.filter { $0.para == targets.inbox }.count) · project folders \(items.filter(\.isUnit).count) (each kept whole)",
                  "by folder: " + Counter(items.map(\.para)).mostCommon.map { "\($0.0) \($0.1)" }.joined(separator: ", ")]
        }
        o.append("passes: " + pySorted(passes.keys).map { "\($0) \(passes[$0]!)" }.joined(separator: ", "))
        o.append("plan hash \(hash.isEmpty ? "(not finished)" : hash)")
        let locked = report["protected"].arr
        if !locked.isEmpty { o.append("locked (never touched): \(locked.count)"); o += locked.map { "  [locked] \($0["src"].text.isEmpty ? "(the chosen folder)" : $0["src"].text + "/"): \($0["reason"].text)" } }
        return o
    }
    /// Turns PARA decisions into user rules, so the next scan starts from what was decided here.
    public func learnedRules(_ existing: [UserRule]) -> [UserRule] {
        if isTidy { return existing }
        var rules = existing
        func add(_ name: String, _ names: [String], _ acts: [UserRule.Action]) {
            if names.isEmpty { return }
            let i: Int
            if let k = rules.firstIndex(where: { $0.name == name }) { i = k } else { rules.insert(UserRule(name: name, conditions: [], actions: acts, any: true), at: 0); i = 0 }
            let have = Set(rules[i].conditions.map(\.value.text))
            rules[i].conditions += pySorted(Set(names)).filter { !have.contains($0) }.map { UserRule.Condition(field: "name", op: "is", value: .string($0)) }
        }
        var folders: [String: [String]] = [:]
        for i in items where !i.isUnit && i.status == .accepted && i.sensitive.isEmpty { folders[i.folder, default: []].append(i.oldName) }
        for f in pySorted(folders.keys) { add("Learned (review): \(f)", folders[f]!, [.init(type: "move", to: f), .init(type: "tag", value: "dirlume-learned")]) }
        add("Learned (review): leave in place", items.filter { !$0.isUnit && $0.status == .rejected }.map(\.oldName), [.init(type: "ignore")])
        return rules
    }
}

extension ReviewPlan {
    /// Wraps a reorganisation proposal as a reviewable, hashed plan.
    public static func from(_ tree: Tree, _ prop: Proposal, method: String, label: String) throws -> ReviewPlan {
        var folders = Set(tree.files.map(\.parent)), items: [PlanItem] = []
        for f in tree.files {
            guard let d = prop.targets[f.id], !d.same(f.rel) else { continue }
            folders.insert(d.parentRel)
            let p = try Apply.inside(tree.root, f.rel)
            var i = PlanItem()
            i.id = String(format: "m%04d", items.count + 1); i.src = f.rel; i.sha256 = try Hash.file(p); i.size = FS.lstat(p)?.size ?? 0; i.ext = TidyNames.splitExt(f.name).ext
            i.oldName = f.name; i.para = d.parentRel; i.name = d.baseName; i.confPara = 1; i.confSubfolder = 1; i.confName = 1; i.whyPara = label; i.whyName = label
            i.change = d.parentRel == f.parent ? "rename" : "folder"
            items.append(i)
        }
        let plan = ReviewPlan(root: tree.root, targets: ParaTargets(buckets: [""] + pySorted(folders.subtracting([""])), source: "tidy"))
        plan.items = items; plan.mode = "tidy"; plan.method = method; plan.stats = ["files": .int(tree.files.count), "method": .string(label)]
        _ = Protector.lockPlan(plan)
        return plan
    }
}
