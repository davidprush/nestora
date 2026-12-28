import Foundation
import NestoraCore

struct Commands {
    static let valued: Set = ["max-files", "skip", "ignore", "method", "algorithm", "clusters", "embed-model", "naming", "template", "version-format", "case", "target-os", "rules", "model", "endpoint", "show", "limit", "proposal", "mode", "dest", "journal",
        "which", "format", "out", "width", "height", "yaw", "pitch", "zoom", "interval", "rounds", "only", "depth", "identical", "delete-identical", "separator", "stray-threshold", "stray-method", "part", "chat-model", "vision-model", "sensitive-min", "sensitive-model",
        "sensitive-ai-min", "by", "reset", "warn-mb", "stop-mb", "vault", "threshold", "batch", "accept", "reject", "pending", "edit", "para", "subfolder", "name", "keeper", "min-confidence", "export", "hash", "confirm", "approve", "files-dir", "staging", "sb-para", "remote",
        "timeout", "files", "use", "chat", "embed", "vision", "load", "get", "set", "pack", "index", "session"]
    static let plain: Set = ["json", "yes", "dry-run", "list", "include-hidden", "no-content", "no-cache", "no-default-skips", "similar", "merge", "no-files", "no-folders", "no-duplicates", "no-sensitive", "sensitive-ai", "sensitive-ai-other", "keep-leading-dates", "stray", "titles",
        "rebuild", "accept-all", "skip-inbox", "learn-rules", "finalize", "rules-only", "no-ocr", "no-rules", "front-matter", "prove", "rules-corpus", "example", "clear", "save", "reset-all", "no-reindex", "date-nest", "rank-model", "verbose", "para-scan"]
    static let help = """
    nestoractl: the command-line helper of Nestora. Nothing moves without an explicit apply.

      scan FOLDER                    read a folder and rank the strategies
      index FOLDER                   build or refresh the content index
      tidy FOLDER [--part next]      propose better names, copies and sensitive files; folders stay
      rules-first FOLDER             propose places from the rule pack
      deep-scan FOLDER --para-scan   propose a full PARA restructure
      review FOLDER [--list] [--accept ID] [--reject ID] [--accept-all] [--finalize]
      plan-hash FOLDER               show the reviewed plan's hash
      apply-plan FOLDER --hash H [--mode in-place|copy --dest NEW] [--dry-run] [--yes]
      propose FOLDER --method para [--show 1]    methods: nestoractl methods
      apply FOLDER --proposal 1 --mode copy --dest NEW | --mode in-place
      undo FOLDER [--list] · recover FOLDER
      dupes · stats · search FOLDER "words ext:pdf" · report · dump · render · watch
      partition FOLDER [--by both] [--reset P01] · handoff · sb-para
      models · naming · rules · settings · themes · methods · swap-protection
      doctor [--prove] · demo-tree NEW-FOLDER [--rules-corpus]

    Permanent deletion exists only here: tidy --identical permanent, then
    apply-plan --confirm "PERMANENTLY DELETE N FILES" with the real count.
    """
    let a: Arguments, st = Settings()
    let limit: Int
    init(_ args: [String]) throws { a = try Arguments(args, valued: Commands.valued, plain: Commands.plain); limit = try a.int("limit") ?? 200 }

    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    func warn(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
    func ask(_ s: String) -> Bool { if a.on("yes") { return true }; print(s + " [y/N] ", terminator: ""); fflush(stdout); return readLine()?.trimmed.lowercased() == "y" }
    func scanConfig() throws -> ScanConfig {
        var c = ScanConfig(settings: st)
        if a.on("no-default-skips") { c.skipDirs = [stateDir] }
        c.skipDirs += a.all("skip"); c.ignore += a.all("ignore")
        if a.on("include-hidden") { c.includeHidden = true }
        if a.on("no-content") { c.extract = false }
        if a.on("no-cache") { c.useCache = false }
        if let m = try a.int("max-files") { c.maxFiles = m }
        return c
    }
    func workspace(scan: Bool = true) throws -> Workspace {
        let w: Workspace
        if let s = a["session"], FS.isFile(s) { w = try Workspace.openSession(s, settings: st); return w }
        w = try Workspace(try a.word(1, "a folder"), settings: st)
        if let r = a["rules"] { w.rules = try rules(r) }
        if let x = a["algorithm"] { guard Workspace.algorithms.contains(where: { $0.0 == x }) else { throw UsageError(text: "Unknown algorithm '\(x)'.") }; w.algorithm = x }
        if scan {
            try w.scan(config: try scanConfig())
            if ["llm", "hybrid"].contains(w.algorithm), a["model"] != nil { for e in try w.analyseWithModel() { warn(e) } }
            w.setAlgorithm(w.algorithm)
        }
        return w
    }
    func rules(_ path: String) throws -> [UserRule] { guard let j = JSON.load(FS.resolve(path)) else { throw NestoraError(.missing, "The rules file could not be read.") }; return try j.arr.map(UserRule.init(json:)) }
    func naming() throws -> NamingConvention? {
        if ["naming", "template", "version-format", "case", "target-os"].allSatisfy({ a[$0] == nil }) { return nil }
        var c = try a["naming"].map(NamingConvention.init(preset:)) ?? NamingConvention(json: st["naming"])
        if let v = a["template"] { c.template = v }; if let v = a["version-format"] { c.versionFormat = v }; if let v = a["case"] { c.textCase = v }; if let v = a["target-os"] { c.targetOS = v }
        try c.validate()
        return c
    }
    func proposed(_ w: Workspace) throws {
        let n = try naming()
        var m = a.all("method")
        if m.isEmpty { m = Workspace.algorithms.contains { $0.0 == w.algorithm && !["rules", "llm", "hybrid"].contains($0.0) } ? ["@" + w.algorithm] : ["keep", "para", "hierarchy", "@tfidf"] }
        for x in m { try w.propose(x, naming: n) }
        w.selected = w.proposals.first?.id
    }
    func pick(_ w: Workspace, _ key: String?) throws -> Proposal {
        if w.proposals.isEmpty { try proposed(w) }
        if let k = key, let n = Int(k) { guard w.proposals.indices.contains(n - 1) else { throw UsageError(text: "There is no proposal \(n).") }; return w.proposals[n - 1] }
        return try w.proposal(key)
    }
    func plan(_ root: String) throws -> ReviewPlan {
        let r = try PathCheck.check(root, .root, mustExist: true)
        guard FS.isFile(ReviewPlan.path(r)) else { throw NestoraError(.missing, "No plan for this folder yet. Run: nestoractl tidy \(q(r))") }
        return try ReviewPlan.load(ReviewPlan.path(r))
    }
    func show(_ p: ReviewPlan) {
        for i in p.items.prefix(limit) {
            let to = i.deletes ? (i.action == "trash" ? "(Trash)" : "(PERMANENT DELETE)") : i.target
            print("\(i.id)  \(i.status.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)) \(p.label(i).padding(toLength: 12, withPad: " ", startingAt: 0)) \(i.src)\(i.isDir ? "/" : "") -> \(to)" + (p.isTidy ? "" : "   [\(fixed(i.confidence, 2)) \(i.source)]") + (p.problems(i).isEmpty ? "" : "   PROBLEM: \(p.problems(i).joined(separator: "; "))"))
        }
        if p.items.count > limit { print("... and \(p.items.count - limit) more (--limit N)") }
    }
    func write(_ text: String) throws { if let o = a["out"] { try FS.writePrivate(FS.resolve(o), text, mode: 0o644); print("Wrote \(o)") } else { print(text) } }

    func run() throws -> Int32 {
        switch a.words.first ?? "help" {
        case "help": print(Commands.help)
        case "scan":
            let w = try workspace()
            if a.on("rank-model") { try w.rankWithModel(); w.notes.forEach(warn) }
            let t = w.tree!
            if a.on("json") {
                print((["root": .string(t.root), "files": .int(t.files.count), "folders": .int(t.dirs.count), "bytes": .int(t.totalSize), "skipped": .int(t.skipped), "strategies": .array(w.strategies.map(\.json)), "bundles": .strs(t.bundles)] as JSON).pretty)
            } else {
                print("\(t.root)\n\(t.files.count) files · \(t.dirs.count) folders · \(formatBytes(t.totalSize)) · \(t.note)\n\nStrategies for this folder:")
                for s in w.strategies { print("  \(fixed(s.score, 2))  \(s.id.padding(toLength: 22, withPad: " ", startingAt: 0)) \(s.label)  (\(s.reasons.joined(separator: "; ")))") }
            }
        case "index":
            let s = try ContentIndex.build(try a.word(1, "a folder"), config: try scanConfig(), path: a["index"])
            if a.on("json") { print((["files": .int(s.files), "dirs": .int(s.dirs), "hashed": .int(s.hashed), "reused": .int(s.reused), "skipped": .int(s.skipped), "errors": .int(s.errors), "bytes_hashed": .int(s.bytes)] as JSON).pretty) } else { s.lines.forEach { print($0) } }
        case "rules-first":
            let r = try RulesFirst.propose(try a.word(1, "a folder"), pack: a["pack"], rules: try a["rules"].map(rules) ?? st["rules"].arr.compactMap { try? UserRule(json: $0) }, identical: a["identical"] ?? "trash", dateNest: a.on("date-nest"), reindex: !a.on("no-reindex"), config: try scanConfig())
            if !a.on("dry-run") { try r.plan.save() }
            let c = r.counts
            print("rules-first: \(c["files"]!) files · matched \(c["claimed"]!) · left alone \(c["leftovers"]!) · identical groups \(c["dupe_groups"]!) (\(c["surplus"]!) extra copies) · sensitive names \(c["sensitive"]!) · proposals \(c["items"]!) · already in place \(c["in_place"]!)")
            if a.on("list") { show(r.plan) }
            if a.on("verbose") { r.leftovers.forEach { print("  left alone: \($0)") } }
            if a.on("json") { print(JSON.counts(c).pretty) }
        case "tidy": return try tidy()
        case "partition": return try partition()
        case "deep-scan":
            let root = try a.word(1, "a folder")
            if !a.on("para-scan"), a["para"] == nil { throw UsageError(text: "A deep scan proposes a full PARA restructure. To keep your folders use: nestoractl tidy \(q(root))\nTo really propose it, add --para-scan.") }
            var c = DeepConfig(settings: st)
            if let v = a["vault"] { c.vault = v }; if let v = try a.num("threshold") { c.threshold = v }; if let v = a["chat-model"] { c.chatModel = v }; if let v = a["vision-model"] { c.visionModel = v }; if let v = a["embed-model"] { c.embedModel = v }; if let v = try a.int("batch") { c.batch = v }
            if a.on("no-ocr") { c.ocr = false }; if a.on("no-rules") { c.useRules = false }; if a.on("no-sensitive") { c.sensitive = false }; if a.on("rules-only") { c.chatModel = ""; c.visionModel = ""; c.embedModel = "" }
            let w = try workspace(scan: false), p = try w.deepScan(c)
            p.lines.forEach { print($0) }
            if a.on("list") { show(p) }
        case "review": return try review()
        case "plan-hash":
            let p = try plan(try a.word(1, "a folder"))
            if p.hash.isEmpty { warn("The plan is not finalised yet: nestoractl review FOLDER --finalize"); return 1 }
            _ = try p.verify(p.hash)
            print(p.hash)
            if let e = a["export"] { try FS.writePrivate(FS.resolve(e), "\(p.hash)  \(ReviewPlan.path(p.root))\n") }
        case "apply-plan": return try applyPlan()
        case "propose":
            let w = try workspace()
            try proposed(w)
            for (i, p) in w.proposals.enumerated() { let s = p.stats(w.tree!); print("\(i + 1). \(p.label)  folders \(s.folders) · top \(s.topLevel) · depth \(s.depth) · moved \(s.moved) · renamed \(s.renamed) · largest \(s.largest)") }
            if let n = try a.int("show") { let p = try pick(w, String(n)), by = w.tree!.byID; for (k, v) in p.targets.sorted(by: { cpLess($0.value, $1.value) }).prefix(limit) where !by[k]!.rel.same(v) { print("  \(by[k]!.rel)  ->  \(v)") } }
            if let s = a["session"] { try w.saveSession(FS.resolve(s)) }
        case "apply": return try apply()
        case "undo":
            let r = try PathCheck.check(try a.word(1, "a folder"), .root, mustExist: true)
            if a.on("list") { for h in Apply.history(r) { print("\(h.id)  \(h.time)  \(h.mode)  \(h.count) changes  \(h.label)\(h.undone ? "  (undone)" : "")\(h.complete ? "" : "  (INTERRUPTED)")") } } else { print(try Apply.undo(r, journal: a["journal"])); Partition.afterUndo(r) }
        case "recover":
            let r = try PathCheck.check(try a.word(1, "a folder"), .root, mustExist: true), bad = Apply.incomplete(r)
            if bad.isEmpty { print("No interrupted apply.") } else if a.on("dry-run") { bad.forEach { print("interrupted: \($0.baseName)") } } else { try Apply.recover(r).forEach { print($0) } }
        case "dump":
            let w = try workspace(), cur = a["which"] == nil || a["which"] == "current", p = cur ? nil : try pick(w, a["which"])
            switch a["format"] ?? "paths" {
            case "paths": pySorted(p.map { Array($0.targets.values) } ?? w.tree!.files.map(\.rel)).forEach { print($0) }
            case "facts": try write(JSON.array(w.tree!.files.map { f in let x = w.facts[f.id]!; return ["rel": .string(f.rel), "para": .string(x.para), "topic": .string(x.topic), "project": .string(x.project), "kind": .string(x.kind), "date": .string(x.date), "confidence": .double(x.confidence), "reason": .string(x.reason), "text": .string(f.excerpt)] }).pretty)
            case "targets": try write(JSON.object(Dictionary(uniqueKeysWithValues: w.tree!.files.map { ($0.rel, .string(p?.targets[$0.id] ?? $0.rel)) })).pretty)
            case "session": if w.proposals.isEmpty { try proposed(w) }; guard let o = a["out"] else { throw UsageError(text: "Give --out FILE for a session.") }; try w.saveSession(FS.resolve(o)); print("Wrote \(o)")
            default: throw UsageError(text: "Formats: paths, facts, targets, session.")
            }
        case "render":
            let w = try workspace(), node = a["which"] == nil || a["which"] == "current" ? FolderNode.current(w.tree!) : FolderNode.proposed(try pick(w, a["which"])), size = CGSize(width: try a.int("width") ?? 1400, height: try a.int("height") ?? 900)
            guard let o = a["out"] else { throw UsageError(text: "Give --out FILE.png or FILE.svg.") }
            var cam = Camera()
            if let v = try a.num("yaw") { cam.yaw += v * .pi / 180 }; if let v = try a.num("pitch") { cam.pitch += v * .pi / 180 }; if let v = try a.num("zoom") { cam.zoom = v }
            let d = a["mode"] == "2d" ? Graph2D.draw(node, size: size) : Graph3D(node).draw(size: size, camera: cam)
            if o.lowercased().hasSuffix(".svg") { try d.svg.write(toFile: FS.resolve(o), atomically: true, encoding: .utf8) } else if let p = d.png(scale: 1) { try p.write(to: URL(fileURLWithPath: FS.resolve(o))) } else { throw NestoraError(.invalid, "The image could not be drawn at this size.") }
            print("Wrote \(o)")
        case "dupes":
            let r = try PathCheck.check(try a.word(1, "a folder"), .root, mustExist: true), res = try Identical.scan(r)
            print("\(res.groups.count) groups, \(res.groups.reduce(0) { $0 + $1.extras.count }) extra copies, \(formatBytes(res.groups.reduce(0) { $0 + $1.reclaim })) reclaimable")
            for g in res.groups.prefix(limit) { print("  keep \(g.keeper)   (\(g.reason))"); g.extras.forEach { print("     extra \($0)") } }
            if a.on("similar") { for g in Similar.groups(try workspace().tree!) { print("  similar: " + g.joined(separator: "  ~  ")) } }
            if a.on("merge"), !res.groups.isEmpty {
                var c = TidyConfig(settings: st); c.renameFiles = false; c.renameFolders = false; c.sensitive = false; c.stray = false; c.titles = false; c.duplicates = true; c.identical = "consolidate"
                let p = try Tidy.scan(r, c, settings: st)
                p.acceptAll()
                if p.count(.accepted) == 0 { print("Nothing to move (the copies are inside kept-together folders)."); return 0 }
                guard ask("Move \(p.count(.accepted)) extra copies to _Duplicates (undoable)?") else { print("Cancelled."); return 1 }
                let h = try p.finalize(); try p.save()
                print("Moved. Journal: \(try p.apply(h).baseName)  (undo: nestoractl undo \(q(r)))")
            }
        case "report": let w = try workspace(), p = try pick(w, a["proposal"]); try write(try Report.write(w.tree!, p, w.facts, a["format"] ?? "md"))
        case "stats": let w = try workspace(), s = FolderStats(w.tree!, w.facts); print(a.on("json") ? s.json.pretty : s.text)
        case "search":
            let w = try workspace(), text = try a.word(2, "search words")
            var d = Set<String>()
            if text.contains("dup:") { d = Set(try Identical.scan(w.root).groups.flatMap(\.members)) }
            let hits = try Search.run(w.tree!, w.facts, text, dupes: d)
            for f in hits.prefix(limit) { print("\(f.rel)\t\(formatBytes(f.size))\t\(w.facts[f.id]?.kind ?? "")") }
            warn("\(hits.count) match(es)")
        case "watch":
            let w = try workspace(), every = try a.num("interval") ?? 10, rounds = try a.int("rounds") ?? 0, wt = Watcher(w.root, every: every)
            print("Watching \(w.root) every \(general(every)) s. Nestora only suggests; Ctrl-C stops.")
            var n = 0
            while rounds == 0 || n < rounds {
                fflush(stdout); Thread.sleep(forTimeInterval: every); n += 1
                let c = wt.poll()
                if c.isEmpty { continue }
                try w.scan(config: try scanConfig())
                let p = try w.propose(a["method"] ?? "para"), by = Dictionary(w.tree!.files.map { ($0.rel, $0.id) }, uniquingKeysWith: { x, _ in x })
                for r in c.added { print("new      \(r)  ->  \(by[r].flatMap { p.targets[$0] } ?? r)") }
                for r in c.changed { print("changed  \(r)") }
                for r in c.removed { print("removed  \(r)") }
            }
        case "handoff", "sb-para": return try handoff()
        case "models":
            for (f, k) in [("use", "llm.model"), ("chat", "deep.chat_model"), ("embed", "deep.embed_model"), ("vision", "deep.vision_model")] { if let v = a[f] { st.set(k, .string(v == "none" ? "" : v)); if f == "use" { st.set("llm.rules_only", false) } } }
            if a.on("rules-only") { st.set("llm.rules_only", true) }
            let f = ModelServer.discover(st)
            for s in f { print("\(s.name): \(s.reachable ? "\(s.models.count) models" : "not running or not installed")"); s.models.forEach { print("   \($0)") } }
            if !f.contains(where: \.reachable) { print(ModelServer.guidance) }
        case "naming":
            if a.on("list") { for p in Naming.presets { print("\(p.id.padding(toLength: 20, withPad: " ", startingAt: 0)) \(p.name)  e.g. \(p.example)") }; return 0 }
            let c = try naming() ?? NamingConvention(json: st["naming"])
            if a.on("save") { st.set("naming", c.json); print("Saved.") }
            let names = Array(a.words.dropFirst())
            for x in names.isEmpty ? Naming.examples : names.map({ let (s, e) = Names.splitExt($0); return NameContext($0, ext: e, date: Names.findDate(s) ?? "") }) { print("\(x.orig)  ->  \(Naming.render(c, x))") }
        case "rules":
            if a.on("example") { print(UserRule.examples.pretty) } else if a.on("clear") { st.set("rules", []); print("Rules cleared.") }
            else if let l = a["load"] { let r = try rules(l); st.set("rules", .array(r.map(\.json))); print("Saved \(r.count) rule(s).") } else { print(st["rules"].arr.isEmpty ? "No rules. See: nestoractl rules --example" : st["rules"].pretty) }
        case "settings":
            if a.on("reset-all") { st.reset(); print("Settings reset.") } else if let s = a["set"], let e = s.firstIndex(of: "=") {
                let k = String(s[..<e]), v = String(s[s.index(after: e)...])
                st.set(k, (try? JSON.parse(v)) ?? .string(v)); print("\(k) = \(st[k].canonical)")
            } else if let g = a["get"] { print(st[g].pretty) } else { print("# \(st.path)\n\(st[""].pretty)") }
        case "themes":
            if let s = a["set"] { guard ["system", "dark", "light", "huddy", "huddy-slate"].contains(s) else { throw UsageError(text: "Themes: system, dark, light, huddy, huddy-slate.") }; st.set("theme", .string(s)) }
            for (i, n) in [("system", "System (default)"), ("dark", "Dark"), ("light", "Light"), ("huddy", "HUDdy"), ("huddy-slate", "HUDdy Slate")] { print("\(st["theme"].text == i ? "●" : "○") \(n)  (\(i))") }
        case "methods":
            for m in Methods.all { print("\(m.id.padding(toLength: 16, withPad: " ", startingAt: 0)) \(m.name): \(m.summary)") }
            print("\nCombine two with '>' (para>type), or use a content grouping: " + Workspace.algorithms.dropFirst(3).map { "@" + $0.0 }.joined(separator: ", "))
        case "swap-protection":
            if a.words.count > 1, a.words[1] != "status" { guard ["on", "off"].contains(a.words[1]) else { throw UsageError(text: "Use on, off or status.") }; st.set("swap.enabled", .bool(a.words[1] == "on")) }
            let wm = try a.num("warn-mb") ?? st["swap.warn_mb"].num ?? 512, sm = try a.num("stop-mb") ?? st["swap.stop_mb"].num ?? 1024
            try SwapGuard.validate(warn: wm, stop: sm)
            st.set("swap.warn_mb", .double(wm)); st.set("swap.stop_mb", .double(sm))
            print("Swap protection \(st["swap.enabled"].flag ?? true ? "ON" : "OFF") · warns after +\(general(wm)) MB · stops after +\(general(sm)) MB (exit 4)")
        case "doctor":
            let c = Doctor.run(st) + (a.on("prove") ? try Doctor.prove() : [])
            if a.on("json") { print(JSON.array(c.map { ["id": .string($0.id), "title": .string($0.title), "state": .string($0.state.rawValue), "detail": .string($0.detail), "help": .string($0.help)] }).pretty) }
            else { for x in c { print("\(["ok": "✓", "optional": "–", "warn": "!", "bad": "✗"][x.state.rawValue]!) \(x.title): \(x.detail)"); if !x.help.isEmpty { print("    \(x.help)") } } }
            return c.contains { $0.state == .bad } ? 1 : 0
        case "demo-tree":
            let p = try a.word(1, "a new folder")
            print("Made: \(a.on("rules-corpus") ? try DemoTree.makeRulesCorpus(p) : try DemoTree.make(p, files: try a.int("files") ?? 120))")
        case "version": print("nestoractl 1.0.0")
        default: throw UsageError(text: "Unknown command '\(a.words[0])'. Try: nestoractl help")
        }
        return 0
    }

    func tidy() throws -> Int32 {
        var c = TidyConfig(settings: st)
        let w = try workspace(scan: false)
        c.only = a.all("only").map { $0.strip("/") }
        if let v = try a.int("depth") { c.depth = v }; if a.on("no-files") { c.renameFiles = false }; if a.on("no-folders") { c.renameFolders = false }; if a.on("no-duplicates") { c.duplicates = false }; if a.on("no-sensitive") { c.sensitive = false }
        if a.on("keep-leading-dates") { c.moveDates = false }; if let v = a["separator"] { c.separator = v }; if a.on("stray") { c.stray = true }; if let v = a["stray-method"] { c.stray = true; c.strayMethod = v }; if let v = try a.num("stray-threshold") { c.strayThreshold = v }
        if a.on("titles") { c.titles = true }; if a.on("sensitive-ai") { c.sensitiveAI = true }; if a.on("sensitive-ai-other") { c.sensitiveAIOther = true }; if let v = a["sensitive-model"] { c.sensitiveModel = v }; if let v = try a.num("sensitive-min") { c.sensitiveMin = v }; if let v = try a.num("sensitive-ai-min") { c.sensitiveAIMin = v }
        if let v = a["identical"] ?? a["delete-identical"] { guard ["consolidate", "trash", "permanent"].contains(v) else { throw UsageError(text: "--identical: consolidate, trash or permanent.") }; c.identical = v }
        if let p = a["part"] {
            guard let ps = Partition.load(w.root) else { throw NestoraError(.missing, "This folder has no parts yet: nestoractl partition \(q(w.root))") }
            guard let id = p == "next" ? ps.next?.id : p else { print("Every part is finished."); return 0 }
            c = try ps.config(id, c)
        }
        let p = try w.tidy(c)
        if a.on("json") { print((["proposals": .int(p.items.count), "stats": p.stats, "report": p.report] as JSON).pretty) } else { p.lines.forEach { print($0) } }
        if a.on("list") { show(p) }
        print("Next: nestoractl review \(q(w.root)) --list")
        return 0
    }
    func partition() throws -> Int32 {
        let r = try PathCheck.check(try a.word(1, "a folder"), .root, mustExist: true)
        var p: Partition
        if let q = Partition.load(r), !a.on("rebuild"), a["by"] == nil { p = q } else { p = try Partition.rebuild(r, by: a["by"], maxFiles: try a.int("max-files")); try p.save() }
        if let id = a.all("skip").last { try p.mark(id, "skipped"); try p.save() }
        if let id = a["reset"] { try p.mark(id, "pending"); try p.save() }
        print("\(p.finished) of \(p.parts.count) parts finished or skipped · by \(p.by), at most \(p.maxFiles) files")
        for x in p.parts { print("  \(x.id)  \(x.status.padding(toLength: 9, withPad: " ", startingAt: 0)) \(String(x.count).padding(toLength: 6, withPad: " ", startingAt: 0)) \(x.label)") }
        return 0
    }
    func review() throws -> Int32 {
        let p = try plan(try a.word(1, "a folder"))
        for i in a.all("accept") { try p.set(i, .accepted) }; for i in a.all("reject") { try p.set(i, .rejected) }; for i in a.all("pending") + a.all("reset") { try p.set(i, .pending) }
        for i in a.all("keeper") { print(try p.nextKeeper(i)) }
        if let e = a["edit"] { try p.edit(e, para: a["para"], subfolder: a["subfolder"], name: a["name"]) }
        if a.on("accept-all") { print("Accepted \(p.acceptAll(min: try a.num("min-confidence"), inbox: !a.on("skip-inbox"))) items.") }
        if a.on("learn-rules") { let r = p.learnedRules(st["rules"].arr.compactMap { try? UserRule(json: $0) }); st.set("rules", .array(r.map(\.json))); print("\(r.count) rules saved.") }
        try p.save()
        if a.on("list") { show(p) }
        print("pending \(p.count(.pending)) · accepted \(p.count(.accepted)) · rejected \(p.count(.rejected))")
        if a.on("finalize") { let h = try p.finalize(); try p.save(); print("plan hash: \(h)") }
        return 0
    }
    func applyPlan() throws -> Int32 {
        let p = try plan(try a.word(1, "a folder"))
        guard let h = a["hash"] else { throw UsageError(text: "Give the reviewed plan's --hash.") }
        let d = try p.dryRun(h), copy = a["mode"] == "copy"
        d.lines.prefix(limit).forEach { print($0) }
        if a.on("dry-run") { print("Dry run passed. Nothing moved."); return 0 }
        if copy, a["dest"] == nil { throw UsageError(text: "--mode copy needs --dest NEW-FOLDER.") }
        if p.permanentCount > 0, a["confirm"] != p.confirmText { warn("This plan deletes \(p.permanentCount) file(s) permanently, with no undo. Add exactly: --confirm \"\(p.confirmText)\""); return 1 }
        guard ask("Apply \(d.lines.count) changes\(copy ? " to a new copy" : " in place")?") else { print("Cancelled. Nothing moved."); return 1 }
        let j = try p.apply(h, copyTo: copy ? a["dest"] : nil, confirm: a["confirm"])
        print("Applied. Journal: \(j)\(copy ? "" : "\nUndo: nestoractl undo \(q(p.root))")")
        return 0
    }
    func apply() throws -> Int32 {
        guard let m = a["mode"], ["in-place", "copy"].contains(m) else { throw UsageError(text: "Choose --mode copy --dest NEW-FOLDER, or --mode in-place.") }
        if m == "copy", a["dest"] == nil { throw UsageError(text: "--mode copy needs --dest NEW-FOLDER.") }
        let w = try workspace()
        if let cp = a["conflict"] { w.conflictPolicy = ConflictPolicy.parse(cp) }
        let p = try pick(w, a["proposal"]), by = w.tree!.byID, ch = p.targets.filter { !by[$0.key]!.rel.same($0.value) }
        for (k, v) in ch.sorted(by: { cpLess($0.value, $1.value) }).prefix(limit) { print("  \(by[k]!.rel)  ->  \(v)") }
        print("\(p.label): \(ch.count) of \(p.targets.count) files change.")
        if a.on("dry-run") { _ = try Apply.check(w.tree!, p); print("Dry run passed. Nothing moved."); return 0 }
        guard ask("Apply \(m == "copy" ? "to a new copy" : "in place")?") else { print("Cancelled. Nothing moved."); return 1 }
        print("Applied. Journal: \(try w.apply(p, copyTo: m == "copy" ? a["dest"] : nil))")
        return 0
    }
    func handoff() throws -> Int32 {
        let sb = a.words[0] == "sb-para", root = try a.word(1, "a folder")
        for (f, k) in [("vault", "handoff.vault"), ("files-dir", "handoff.files_dir"), ("staging", sb ? "sbpara.staging" : "handoff.staging"), ("sb-para", "sbpara.path"), ("remote", "sbpara.remote")] { if let v = a[f] { st.set(k, .string(v)) } }
        if a.on("front-matter") { st.set("handoff.front_matter", true) }
        if sb {
            let c = try a.word(2, "propose, list, apply N, pull or cleanup")
            var ok = false
            if SbPara.writes.contains(c), let h = a["hash"], let g = a["approve"] { let m = try Handoff.manifest(try plan(root), h, st); ok = g.count >= 12 && m.hash.hasPrefix(g.lowercased()) }
            let r = try SbPara.run(c, number: a.words.count > 3 ? Int(a.words[3]) : nil, approved: ok, st, avoid: [FS.resolve(root)])
            print(r.output)
            return Int32(r.code)
        }
        guard let h = a["hash"] else { throw UsageError(text: "Give the reviewed plan's --hash.") }
        let p = try plan(root), m = try Handoff.manifest(p, h, st)
        print("\(m.entries.count) items · vault \(m.entries.filter { $0.area == "vault" }.count) · files folder \(m.entries.filter { $0.area == "files" }.count)\nmanifest hash: \(m.hash)")
        if a.on("list") { for e in m.entries.prefix(limit) { print("  \(e.area)/\(e.rel)  ->  \(e.destination)") } }
        if let g = a["approve"] { let r = try Handoff.export(p, h, approve: g, st); print("Exported \(r.count) verified copies to \(r.folder). Your vault was not touched.") } else { print("Nothing written. To export copies, add --approve with the manifest hash.") }
        return 0
    }
}
