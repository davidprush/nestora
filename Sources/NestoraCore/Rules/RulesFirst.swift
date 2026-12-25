// Rules-first: the content index, the rule pack and identical files become one plan for review. No model, nothing moves.
import Foundation

public struct RulesFirstResult { public let plan: ReviewPlan, counts: [String: Int], leftovers: [String], index: IndexSummary?, pack: String }

public enum RulesFirst {
    public static let buckets = ["Documents", "Spreadsheets", "Presentations", "Images", "Audio", "Video", "Archives", "Code"]
    public static func propose(_ rootIn: String, pack packPath: String? = nil, rules: [UserRule] = [], identical: String = "trash", dateNest: Bool = false, reindex: Bool = true,
                               config: ScanConfig = ScanConfig(), op: Operation = Operation("rules")) throws -> RulesFirstResult {
        let root = try PathCheck.check(rootIn, .root, mustExist: true), pack = try RulePack.load(packPath)
        if !["trash", "consolidate"].contains(identical) { throw NestoraError(.invalid, "A rules-first plan never deletes permanently.") }
        let sum = reindex ? try ContentIndex.build(root, config: config, op: op) : nil
        let rows = try ContentIndex.rows(root, fresh: !reindex), prot = Protector(root), now = Date().timeIntervalSince1970
        op.begin("Matching rules", rows.count)
        var files: [IndexRow] = []
        for r in rows {
            if r.isDir { if r.skip == "bundle", let l = prot.lock(for: r.rel) { prot.note(l) }; continue }
            if !r.skip.isEmpty || r.sha.isEmpty { continue }
            if let l = prot.lock(for: r.rel) { prot.note(l) } else { files.append(r) }
        }
        let skipped = rows.filter { !$0.isDir && (!$0.skip.isEmpty || $0.sha.isEmpty) }
        struct Group { let id: String, members: [String], keeper: String, reason: String, reportOnly: Bool }
        var groups: [Group] = [], surplus: [String: Int] = [:], keeperOf: [String: Int] = [:], inodes = Set<String>()
        for (sha, m) in Dictionary(grouping: files.filter { $0.size > 0 && inodes.insert("\($0.dev):\($0.ino)").inserted }, by: \.sha).filter({ $0.value.count > 1 }).sorted(by: { cpLess($0.value[0].rel, $1.value[0].rel) }) {
            let (best, why) = Identical.chooseKeeper(m.map { Identical.Entry(rel: $0.rel, name: $0.name, parent: $0.rel.parentRel, size: $0.size, mtimeNs: $0.mtimeNs) })
            let g = Group(id: "g" + sha.cprefix(12), members: m.map(\.rel), keeper: best.rel, reason: why, reportOnly: m.contains { !$0.hint.isEmpty })
            if !g.reportOnly { for x in g.members where x != g.keeper { surplus[x] = groups.count } }
            keeperOf[g.keeper] = groups.count
            groups.append(g)
        }
        var items: [PlanItem] = [], leftovers: [String] = [], inPlace: [String] = [], userKept: [String] = [], userN = 0
        for r in files {
            try op.check()
            op.step(r.rel)
            var i = PlanItem()
            i.src = r.rel; i.sha256 = r.sha; i.size = r.size; i.ext = TidyNames.splitExt(r.name).ext; i.oldName = r.name; i.name = r.name; i.confPara = 1; i.confSubfolder = 1; i.confName = 1; i.whyName = "name kept"
            func done(_ folder: String, _ change: String) {
                if folder == r.rel.parentRel, i.action.isEmpty { inPlace.append(r.rel); return }
                if !folder.isEmpty, folder != r.rel.parentRel, let l = prot.lock(for: folder) { prot.note(l); return }
                i.para = folder; i.change = change; items.append(i)
            }
            if let n = surplus[r.rel] {
                let g = groups[n]
                i.source = "dupes"; i.rule = "identical:\(g.id)"; i.keeper = g.keeper; i.group = g.id
                i.whyPara = "identical copy of the keeper (\(g.reason)); " + (identical == "trash" ? "to the Trash" : "moved into _Duplicates")
                if identical == "trash" { i.action = "trash"; done(r.rel.parentRel, "identical") } else { done(joinPath("_Duplicates", r.rel.parentRel), "identical") }
                continue
            }
            let kg = keeperOf[r.rel]
            if let g = kg { i.keeper = r.rel; i.group = groups[g].id }
            if !r.hint.isEmpty { i.sensitive = r.hint; i.rule = "sensitive-name:\(r.hint)"; i.whyPara = "name or extension hint: \(r.hint)"; done("\(Sensitive.folder)/\(r.hint)", "sensitive"); continue }
            if !rules.isEmpty {
                let f = FileNode(id: r.rel, rel: r.rel, name: r.name, ext: r.ext, size: r.size, mtime: stamp("yyyy-MM-dd", Date(timeIntervalSince1970: Double(r.mtimeNs) / 1e9)), mtimeNs: r.mtimeNs), o = UserRule.evaluate(rules, f, nil, now: now)
                if o.ignore { userKept.append(r.rel); continue }
                if let d = o.folder { userN += 1; i.source = "user-rule"; i.rule = o.rules.joined(separator: ", "); i.whyPara = "user rule \(o.rules[0])"; done(d.joined(separator: "/"), "folder"); continue }
            }
            if let m = pack.match(r, now) {
                var d = m.folder!
                if dateNest, buckets.contains(String(d.prefix { $0 != "/" })) { let t = Date(timeIntervalSince1970: Double(r.mtimeNs) / 1e9); d += "/\(stamp("yyyy", t))/\(stamp("yyyy-MM", t))" }
                i.source = kg == nil ? "rules" : "dupes"; i.rule = m.name; i.whyPara = "rule \(m.name)" + (kg == nil ? "" : " (keeper of an identical group)")
                done(d, "folder"); continue
            }
            if kg != nil { inPlace.append(r.rel) } else { leftovers.append(r.rel) }
        }
        for n in items.indices { items[n].id = String(format: "r%05d", n + 1) }
        // Decisions already made on an unchanged item are kept.
        if let old = try? ReviewPlan.load(ReviewPlan.path(root)), old.method == "rules-first" {
            let key = { (i: PlanItem) in [i.src, i.sha256, i.para, i.name, i.action, i.keeper] }, prev = Dictionary(old.items.map { (key($0), $0.status) }, uniquingKeysWith: { a, _ in a })
            for n in items.indices { if let s = prev[key(items[n])] { items[n].status = s } }
        }
        let folders = Set(rows.filter { $0.isDir }.map(\.rel) + files.map { $0.rel.parentRel } + items.flatMap { $0.para.pathPrefixes }).subtracting([""])
        let plan = ReviewPlan(root: root, targets: ParaTargets(buckets: [""] + pySorted(folders), source: "tidy"))
        let counts = ["files": files.count, "claimed": files.count - leftovers.count, "leftovers": leftovers.count, "dupe_groups": groups.count, "surplus": surplus.count, "sensitive": items.filter { !$0.sensitive.isEmpty }.count,
                      "items": items.count, "in_place": inPlace.count, "user_rule": userN + userKept.count, "skipped": skipped.count, "protected": prot.locks.count]
        plan.items = items; plan.skipped = skipped.map { ["src": .string($0.rel), "reason": .string($0.skip.isEmpty ? "unhashed" : $0.skip)] }; plan.mode = "tidy"; plan.identical = identical; plan.method = "rules-first"
        plan.passes = ["index": reindex ? "refreshed" : "current (checked, not refreshed)", "rules": "simulated (\(pack.label))", "identical": "\(groups.count) groups"]
        plan.stats = .counts(counts)
        plan.report = ["leftovers": .strs(leftovers), "in_place": .strs(pySorted(inPlace)), "user_kept": .strs(userKept), "identical": ["projects": [], "folder": "_Duplicates", "totals": .counts(["groups": groups.count, "extras": surplus.count]),
            "groups": .array(groups.map { ["id": .string($0.id), "keeper": .string($0.keeper), "members": .strs($0.members), "reason": .string($0.reason), "project": [], "report_only": .bool($0.reportOnly)] })]]
        _ = Protector.lockPlan(plan)
        return RulesFirstResult(plan: plan, counts: counts, leftovers: leftovers, index: sum, pack: pack.label)
    }
}
