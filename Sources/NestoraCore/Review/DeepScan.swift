// The optional PARA scan: text, optional OCR and captions, clusters, then a proposal per file for review.
// Whole projects stay whole, sensitive files never reach a model, and anything unsure goes to the Inbox.
import Foundation

public struct DeepConfig {
    public var threshold = 0.7, vault = "", batch = 4, maxText = 1500, clusters = 0, useRules = true, sensitive = true, ocr = true, context = 2048
    public var chatModel = "", visionModel = "", embedModel = "", timeout = 300.0
    public init() {}
    public init(settings s: Settings) {
        threshold = s["deep.threshold"].num ?? 0.7; vault = s["deep.vault"].text; batch = s["deep.batch"].int ?? 4; maxText = s["deep.max_text"].int ?? 1500; clusters = s["deep.clusters"].int ?? 0
        useRules = s["deep.use_rules"].flag ?? true; ocr = s["deep.ocr"].text != "off"; context = s["deep.num_ctx"].int ?? 2048; timeout = s["deep.timeout"].num ?? 300
        chatModel = s["deep.chat_model"].text; visionModel = s["deep.vision_model"].text; embedModel = s["deep.embed_model"].text
    }
}

public enum DeepScan {
    typealias Propose = ([JSON], ParaTargets) throws -> [JSON]
    static let system = """
    You are a careful local file librarian using the PARA method: Projects have a goal and a deadline; Areas are ongoing responsibilities; Resources are reference material; Archives are inactive. For EACH file choose:
    - para: exactly one of the allowed folders listed in "targets" (copy the name exactly) - subfolder: an existing subfolder of it, or ONE short new folder name (1-4 words), or ""
    - name: 2-8 descriptive words for a new file name (no date, no extension, no slashes) - para_confidence, subfolder_confidence, name_confidence: 0..1 (below 0.7 means unsure)
    - para_reason, subfolder_reason, name_reason: one short sentence each, no personal details
    Inputs of kind "project folder" are classified as ONE unit; keep the existing name unless it is meaningless. Do not invent facts.
    Return only JSON: {"files":[{"id":"","para":"","para_confidence":0.0,"para_reason":"","subfolder":"","subfolder_confidence":0.0,"subfolder_reason":"","name":"","name_confidence":0.0,"name_reason":""}]}
    """
    private static func short(_ s: String, _ n: Int = 140) -> String { s.compacted.cprefix(n) }
    private static func conf(_ j: JSON) -> Double { max(0, min(1, j.num ?? 0)) }
    private static let leadDate = Rx(#"^(\d{4}(?:-\d{2}){0,2})(?!\d)[-_ ]*(.*)$"#), nonWord = Rx(#"[^\w]+"#)
    private static func dateLast(_ s: String, _ d: String) -> String {
        var stem = s, date = d
        if let m = leadDate.match(s) { if m[2]!.isEmpty { return s }; date = d.isEmpty ? m[1]! : d; stem = m[2]! }
        return date.isEmpty || stem.contains(date) ? stem : "\(stem)-\(date)"
    }
    static func rulesName(_ f: FileNode, _ fa: Facts) -> String {
        let stem = Names.splitExt(fa.newName.isEmpty ? f.name : fa.newName).stem
        return Para.cleanName(dateLast(stem, Names.findDate(stem) ?? fa.date), ext: f.ext)
    }
    static func modelName(_ words: String, _ f: FileNode, _ fa: Facts) -> String {
        let (s, e) = Names.splitExt(words.trimmed), w = !e.isEmpty && e.lowercased() == f.ext.lowercased() ? s : words
        let slug = nonWord.split(w.lowercased()).filter { !$0.isEmpty }.joined(separator: "-").cprefix(90).strip("-")
        return slug.isEmpty ? "" : Para.cleanName(dateLast(slug, Names.findDate(slug) ?? fa.date), ext: f.ext)
    }
    private static func place(_ row: JSON, _ t: ParaTargets, _ th: Double, _ i: inout PlanItem, forced: String? = nil) {
        let inbox = t.inbox
        var cp = conf(row["para_confidence"]), wp = short(row["para_reason"].text), ws = short(row["subfolder_reason"].text), b = t.bucket(for: row["para"].text)
        let cs = conf(row["subfolder_confidence"])
        if let f = forced { b = inbox; wp = "\(f); \(wp)".cprefix(160); i.source = "inbox" }
        else if b == nil { b = inbox; cp = 0; wp = "proposed folder is not a known PARA folder"; i.source = "inbox" }
        else if cp < th, b != inbox { b = inbox; wp = "confidence \(fixed(cp, 2)) < \(general(th)): \(wp)".cprefix(160); i.source = "inbox" }
        var sub = b == inbox ? "" : Para.cleanFolder(row["subfolder"].text)
        if !sub.isEmpty, cs < th { sub = ""; ws = "subfolder confidence \(fixed(cs, 2)) < \(general(th))" }
        if !sub.isEmpty { do { (b!, sub) = try Para.validate(t, b!, sub) } catch { sub = ""; ws = short("subfolder refused: \(describe(error))", 160) } }
        i.para = b!; i.subfolder = sub; i.confPara = pyRound(cp, 3); i.confSubfolder = sub.isEmpty ? 0 : pyRound(cs, 3); i.whyPara = wp
        i.whySubfolder = !sub.isEmpty || ws.contains("refused") || ws.contains("<") ? ws : ""
    }
    static func decide(_ f: FileNode, _ fa: Facts, _ row: JSON, _ t: ParaTargets, _ th: Double, _ i: inout PlanItem) {
        place(row, t, th, &i)
        var cn = conf(row["name_confidence"]), wn = short(row["name_reason"].text)
        let raw = row["name"].text
        var name = raw.isEmpty ? "" : modelName(raw, f, fa)
        if name.isEmpty || cn < th || !Para.nameIssues(name, ext: f.ext).isEmpty {
            name = rulesName(f, fa)
            if raw.isEmpty { cn = max(cn, 0.75) } else { wn = (cn < th ? "name confidence \(fixed(cn, 2)) < \(general(th))" : "model name invalid") + "; rules name used" }
        }
        if !Para.nameIssues(name, ext: f.ext).isEmpty { name = Para.cleanName(f.ext.isEmpty ? f.name : f.name.rpart(".").head, ext: f.ext) }
        let c = TidyNames.check(f.name)
        if !c.bad, Para.nameIssues(f.name, ext: f.ext).isEmpty { name = f.name; cn = 1; wn = "name already good: kept" }
        else if !c.new.isEmpty, !c.needsTitle, Para.nameIssues(c.new, ext: f.ext).isEmpty { name = c.new; cn = max(cn, 0.9); wn = "tidied: \(c.reason)" }
        let moved = TidyNames.moveDateToEnd(name)
        if !moved.same(name), Para.nameIssues(moved, ext: f.ext).isEmpty { name = moved; wn += "; leading date moved to the end" }
        i.name = name; i.confName = pyRound(cn, 3); i.whyName = wn
    }
    static func decideUnit(_ u: Unit, _ row: JSON, _ t: ParaTargets, _ th: Double, _ i: inout PlanItem) {
        place(row, t, th, &i, forced: u.kind == "mixed" ? "mixed or unclear project folder: kept whole in the Inbox for review" : nil)
        i.name = u.name; i.whyName = "folder name kept"; i.confName = 1
        let p = Para.cleanFolder(row["name"].text)
        if u.kind != "code", !p.isEmpty, p != u.name, conf(row["name_confidence"]) >= th, Para.nameIssues(p).isEmpty { i.name = p; i.whyName = short(row["name_reason"].text) }
        if !Para.nameIssues(i.name).isEmpty { let c = Para.cleanFolder(i.name); i.name = c.isEmpty ? "project" : c }
    }
    static func rulesRow(_ fa: Facts, _ t: ParaTargets, _ cluster: String) -> JSON {
        let topic = fa.topic.isEmpty || ["general", "other"].contains(fa.topic.lowercased()) ? cluster : fa.topic
        return ["para": .string(t.bucket(for: fa.para) ?? t.inbox), "para_confidence": .double(fa.confidence), "para_reason": .string("rules: \(fa.reason)"), "subfolder": .string(Para.cleanFolder(topic)),
                "subfolder_confidence": .double(pyRound(fa.confidence * 0.9, 3)), "subfolder_reason": "rules: topic from path or content", "name": "", "name_confidence": 0.75, "name_reason": "name from rules"]
    }
    static func unitRow(_ u: Unit, _ t: ParaTargets) -> JSON {
        let (b, c, why) = u.kind == "code" ? (t.bucket(for: "Projects"), 0.8, "rules: coding project (\(u.markers.joined(separator: ", ")))") : u.kind == "research" ? (t.bucket(for: "Resources"), 0.75, "rules: research or reference folder kept together") : (nil, 0, "mixed project folder: review it")
        return ["para": .string(b ?? t.inbox), "para_confidence": .double(b == nil ? 0 : c), "para_reason": .string(why), "name": .string(u.name), "name_confidence": 1.0, "name_reason": "folder name kept"]
    }
    private static func tokens(_ s: String) -> Int { s.clen / 3 + 1 }
    static func ask(_ m: ModelServer, _ batch: [JSON], _ t: ParaTargets) throws -> [JSON] {
        // The folder list shrinks until it takes at most a quarter of the context.
        var k = 40, tgt: JSON = [:]
        repeat { tgt = .object(Dictionary(uniqueKeysWithValues: t.buckets.map { ($0, JSON.strs(Array((t.subfolders[$0] ?? []).prefix(k)))) })); if k == 0 { break }; k = k > 8 ? k / 2 : k - 1 } while tokens(tgt.canonical) > m.context / 4
        let user = (["targets": tgt, "files": .array(batch)] as JSON).canonical, room = m.context - tokens(system) - tokens(user) - 24
        var rows = try JSON.extract(try m.chat(system: system, user: user, json: true, maxTokens: max(60 + 260 * batch.count, min(400 + 350 * batch.count, room)), temperature: 0))["files"].arr.filter(\.isObject)
        if batch.count == 1, rows.count == 1 { rows[0]["id"] = batch[0]["id"] }
        return rows
    }

    public static func run(_ rootIn: String, _ cfg: DeepConfig = DeepConfig(), rules: [UserRule] = [], settings: Settings? = nil, op: Operation = Operation("deep scan"), log: ActivityLog? = nil) throws -> ReviewPlan {
        try run(rootIn, cfg, rules: rules, settings: settings, op: op, log: log, propose: nil)
    }
    static func run(_ rootIn: String, _ cfg: DeepConfig, rules: [UserRule], settings: Settings?, op: Operation, log: ActivityLog?, propose given: Propose?) throws -> ReviewPlan {
        if !(0...1 ~= cfg.threshold) { throw NestoraError(.invalid, "The confidence threshold must be between 0 and 1.") }
        let root = try PathCheck.check(rootIn, .root, mustExist: true)
        var targets = try ParaTargets.load(cfg.vault)
        if !cfg.vault.isEmpty { let v = FS.resolve(cfg.vault); if v.isUnder(root) || root.isUnder(v) { throw NestoraError(.refused, "The PARA vault and the scanned folder must not contain each other.") } }
        let st = settings ?? Settings(), cache = WorkCache(root), prot = Protector(root)
        var warnings: [String] = [], passes: [String: String] = [:], skipped: [JSON] = []
        var sc = ScanConfig(settings: st); sc.extract = false
        var tree = try Scanner.scan(root, sc, op: op, log: log)
        let rm = Projects.markers(in: root)
        var whole = !rm.isEmpty && Projects.classify(rm, Counter(tree.files.map { $0.ext.isEmpty ? $0.name.lowercased() : $0.ext })) != "mixed"
        if let l = prot.rootLock { warnings.append("The chosen folder is locked (\(l.reason)). Choose the folder that contains it."); prot.note(l); whole = true }
        else if whole { warnings.append("The chosen folder is itself a project (\(rm.joined(separator: ", "))). Projects are kept whole, so nothing inside it is reorganised. Choose the folder that contains it.") }
        else if !rm.isEmpty { warnings.append("The chosen folder has project markers (\(rm.joined(separator: ", "))) but holds mostly ordinary files, so it is organised normally.") }
        if whole { tree.files = [] }
        for f in tree.files { if let l = prot.lock(for: f.rel) { prot.note(l) } }
        for b in tree.bundles { if let l = prot.lock(for: b) { prot.note(l) } }
        let units = whole ? [] : Projects.detectUnits(root).filter { prot.lock(for: $0.rel) == nil }
        let closed = units.map { $0.rel + "/" } + prot.locks.keys.filter { !$0.isEmpty }.map { $0 + "/" }
        let inside = tree.files.filter { f in closed.contains { f.rel.hasPrefix($0) } }.count
        var files: [FileNode] = [], shas: [String: String] = [:], sens: [(FileNode, SensitiveHit)] = []
        op.begin("Hashing", tree.files.count)
        for f in tree.files where !closed.contains(where: { f.rel.hasPrefix($0) }) {
            try op.check()
            op.step(f.rel)
            if let p = f.meta["placeholder"].str { skipped.append(["src": .string(f.rel), "reason": .string(p)]); continue }
            guard let h = try? cache.sha(root, f.rel, f.size, f.mtimeNs) else { skipped.append(["src": .string(f.rel), "reason": "unreadable"]); continue }
            shas[f.id] = h
            if cfg.sensitive, let s = Sensitive.detect(root + "/" + f.rel, name: f.name), s.confidence >= 0.6 { sens.append((f, s)) } else { files.append(f) }
        }
        passes["sensitive"] = cfg.sensitive ? "ran (\(sens.count) files kept away from every model)" : "off"
        passes["a"] = "ran (\(units.count) project folders kept whole, \(inside) files inside)"

        op.begin("Reading text", files.count)
        for i in files.indices { try op.check(); let r = cache.read(root, files[i].rel, files[i].ext, files[i].size, shas[files[i].id]!, ocr: cfg.ocr); files[i].excerpt = r.text; files[i].meta = r.meta; op.step(files[i].rel) }
        passes["b"] = "ran (OCR \(cfg.ocr ? "on, built into macOS" : "off"))"

        var server: ModelServer?
        func connect(_ m: String, _ what: String) -> ModelServer? {
            if m.isEmpty { return nil }
            do { let s = try ModelServer.connect(st, model: m, op: op, log: log); s.timeout = cfg.timeout; s.context = cfg.context; return s } catch { warnings.append("\(what): \(describe(error))"); return nil }
        }
        var captions: [String: String] = [:]
        if let s = connect(cfg.visionModel, "Captions") {
            let im = files.filter { Extract.imageExt.contains($0.ext) && $0.size <= 20_000_000 }
            op.begin("Describing images", im.count)
            for f in im {
                let k = WorkCache.key(shas[f.id]!, "caption", s.model)
                if let c = cache.get(k)?.str { captions[f.id] = c } else {
                    do { let c = try s.caption(root + "/" + f.rel, model: s.model); cache.put(k, .string(c)); captions[f.id] = c } catch let e as NestoraError where e.kind == .model { log?.add(.warn, "Caption failed: \(e.message)") }
                }
                op.step(f.rel)
            }
            s.finish()
        }
        passes["c"] = captions.isEmpty ? "skipped: no vision model or no images" : "ran (\(captions.count) captions)"

        let facts = Dictionary(uniqueKeysWithValues: files.map { ($0.id, FactRules.guess($0)) })
        var clusters: [String: String] = [:]
        if files.count >= 2 {
            op.begin("Grouping by content", files.count)
            let docs = files.map { Cluster.docText($0, facts[$0.id]) + " " + (captions[$0.id] ?? "") }, tok = docs.map(Cluster.tokens), k = Cluster.chooseK(files.count, cfg.clusters)
            var vecs = Cluster.tfidf(tok), how = "TF-IDF"
            if let s = connect(cfg.embedModel, "Embeddings") {
                do { vecs = try s.embed(docs, model: s.model).map { Cluster.unit(Cluster.Vec($0.enumerated().map { ($0.offset, $0.element) })) }; how = "embeddings" } catch let e as NestoraError where e.kind == .model { warnings.append("Embeddings: \(e.message) Word clusters were used.") }
                s.finish()
            }
            let labels = try Cluster.kmeans(vecs, k, op: op), nm = Cluster.names(labels, tok)
            for (f, l) in zip(files, labels) { clusters[f.id] = nm[l]!.replacingOccurrences(of: "-", with: " ") }
            passes["d"] = "ran (\(how), \(Set(labels).count) clusters)"
        } else { passes["d"] = "skipped: fewer than 2 files" }

        var rows: [String: (JSON, String)] = [:], hint: [String: String] = [:], left = Set<String>()
        for f in files where cfg.useRules && !rules.isEmpty {
            let o = UserRule.evaluate(rules, f, facts[f.id])
            if o.ignore { left.insert(f.id); continue }
            guard let d = o.folder, !d.isEmpty else { continue }
            if let b = !Para.category(d[0]).isEmpty || targets.buckets.contains(d[0]) ? targets.bucket(for: d[0]) : nil, let (pb, ps) = try? Para.validate(targets, b, d.dropFirst().joined(separator: "/")) {
                rows[f.id] = (["para": .string(pb), "para_confidence": 1.0, "para_reason": .string("user rule: \(o.rules[0])".cprefix(120)), "subfolder": .string(ps), "subfolder_confidence": 1.0, "subfolder_reason": "user rule", "name": "", "name_confidence": 0.75, "name_reason": "name from rules"], "user-rule")
            } else { hint[f.id] = d.joined(separator: "/") }
        }
        var jobs: [(String, JSON, String)] = files.filter { rows[$0.id] == nil && !left.contains($0.id) }.map { f in
            (f.id, ["id": .string(f.id), "current_name": .string(f.name), "kind": .string(facts[f.id]!.kind), "date": .string(facts[f.id]!.date), "text": .string(f.excerpt.cprefix(cfg.maxText)), "caption": .string(captions[f.id] ?? ""), "cluster": .string(clusters[f.id] ?? ""), "rule_hint": .string(hint[f.id] ?? "")], shas[f.id]!)
        }
        let digests = units.map { Projects.digest(root + "/" + $0.rel) }
        for (n, u) in units.enumerated() { jobs.append(("u\(n + 1)", ["id": .string("u\(n + 1)"), "current_name": .string(u.name), "kind": "project folder", "markers": .strs(u.markers), "readme": .string(u.readme.cprefix(cfg.maxText))], digests[n].sha)) }
        server = given == nil ? connect(cfg.chatModel, "PARA proposals") : nil
        let propose: Propose? = given ?? server.map { s in { try ask(s, $0, $1) } }, mname = server?.model ?? "model", total = jobs.count
        if let propose {
            op.begin("Asking the local model", jobs.count)
            func key(_ sha: String) -> String { WorkCache.key(sha, "propose", mname, "nestora-1:\(targets.fingerprint)") }
            var cachedN = 0, ok = 0, streak = 0, last = ""
            jobs = jobs.filter { j in if let r = cache.get(key(j.2)) { rows[j.0] = (r, "model"); cachedN += 1; return false }; return true }
            var queue = stride(from: 0, to: jobs.count, by: max(1, cfg.batch)).map { Array(jobs[$0..<min($0 + max(1, cfg.batch), jobs.count)]) }
            while !queue.isEmpty {
                try op.check()
                let b = queue.removeFirst()
                do {
                    let got = try propose(b.map(\.1), targets), before = ok
                    for j in b { if let r = got.first(where: { $0["id"].text == j.0 }) { rows[j.0] = (r, "model"); cache.put(key(j.2), r); ok += 1 } }
                    if ok > before { streak = 0 } else { streak += 1; last = "the reply listed none of the files" }
                } catch let e as NestoraError where e.kind == .model || e.kind == .invalid {
                    last = e.message
                    if last.contains("did not answer within"), b.count > 1 { queue.insert(contentsOf: [Array(b[..<(b.count / 2)]), Array(b[(b.count / 2)...])], at: 0); continue }
                    streak += 1
                    if last.contains("not reachable") || (streak >= 3 && ok == 0) { break }
                }
                op.done += b.count
            }
            server?.finish()
            passes["e"] = "ran (model \(ok), cached \(cachedN), rules \(total - ok - cachedN))"
            if ok + cachedN < total { warnings.append("The model answered for \(ok + cachedN) of \(total) items\(last.isEmpty ? "" : " (\(last))"); rules decided the rest, and unsure items went to the Inbox.") }
        } else { passes["e"] = "ran (rules only)" }

        var items: [PlanItem] = []
        func keepOut(_ i: inout PlanItem) { let f = (i.folder + "/").lowercased(); if closed.contains(where: { f.hasPrefix($0.lowercased()) }) { i.subfolder = ""; i.confSubfolder = 0; i.whySubfolder = "that subfolder is a project folder; not split" } }
        for f in files {
            var i = PlanItem()
            i.id = f.id; i.src = f.rel; i.sha256 = shas[f.id]!; i.size = f.size; i.ext = f.ext; i.oldName = f.name; i.cluster = clusters[f.id] ?? ""
            let (row, src) = rows[f.id] ?? (rulesRow(facts[f.id]!, targets, i.cluster), left.contains(f.id) ? "user-rule" : "rules")
            i.source = src
            decide(f, facts[f.id]!, row, targets, cfg.threshold, &i)
            keepOut(&i)
            if left.contains(f.id) { i.status = .rejected; i.whyPara = "user rule: leave in place" }
            items.append(i)
        }
        if !sens.isEmpty, !targets.buckets.contains(Sensitive.folder) { targets.buckets.append(Sensitive.folder) }
        for (f, h) in sens {
            var i = PlanItem()
            i.id = f.id; i.src = f.rel; i.sha256 = shas[f.id]!; i.size = f.size; i.ext = f.ext; i.oldName = f.name; i.name = Para.nameIssues(f.name, ext: f.ext).isEmpty ? f.name : Para.cleanName(f.ext.isEmpty ? f.name : f.name.rpart(".").head, ext: f.ext)
            i.para = Sensitive.folder; i.subfolder = h.category; i.confPara = h.confidence; i.confSubfolder = h.confidence; i.confName = 1; i.whyPara = h.why; i.whySubfolder = "sensitive category"; i.whyName = "name kept"; i.change = "sensitive"; i.sensitive = h.category
            items.append(i)
        }
        for (n, u) in units.enumerated() {
            var i = PlanItem()
            i.id = "u\(n + 1)"; i.src = u.rel; i.sha256 = digests[n].sha; i.files = digests[n].files; i.size = digests[n].size; i.oldName = u.name; i.kind = "unit"; i.unitKind = u.kind; i.markers = u.markers
            let (row, src) = rows[i.id] ?? (unitRow(u, targets), "rules")
            i.source = src
            decideUnit(u, row, targets, cfg.threshold, &i)
            keepOut(&i)
            items.append(i)
        }
        let plan = ReviewPlan(root: root, targets: targets)
        plan.threshold = cfg.threshold; plan.items = items; plan.skipped = skipped; plan.passes = passes; plan.warnings = warnings
        plan.models = ["chat": .string(server?.model ?? ""), "vision": .string(cfg.visionModel), "embed": .string(cfg.embedModel)]
        plan.stats = ["files": .int(tree.files.count), "proposed": .int(items.count), "units": .int(units.count), "files_in_units": .int(inside), "inbox": .int(items.filter { $0.para == targets.inbox }.count)]
        if !prot.report.isEmpty { plan.report["protected"] = .array(prot.report) }
        _ = Protector.lockPlan(plan)
        return plan
    }
}
