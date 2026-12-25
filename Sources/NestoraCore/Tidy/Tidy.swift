// Tidy: keeps your folders and fixes names, sets identical copies aside, and moves sensitive files to one private folder.
// It only proposes. A second run after applying proposes nothing new.
import Foundation

public struct TidyConfig {
    public var only: [String] = [], depth = 0, renameFiles = true, renameFolders = true, duplicates = true, moveDates = true, separator = "auto"
    public var stray = false, strayMethod = "names", strayThreshold = 0.25, strayMargin = 0.15, embedModel = "nomic-embed-text", strayEmbedThreshold = 0.6, strayEmbedMargin = 0.05
    public var files: Set<String>?, dirs: Set<String>?, part = "", titles = false, dupFolder = "_Duplicates", identical = "consolidate"
    public var sensitive = true, sensitiveMin = 0.6, sensitiveAI = false, sensitiveModel = "", sensitiveAIOther = false, sensitiveAIMin = 0.8, sensitiveAIMax = 300, ocr = false
    public init() {}
    public init(settings s: Settings) {
        renameFiles = s["tidy.rename_files"].flag ?? true; renameFolders = s["tidy.rename_folders"].flag ?? true; duplicates = s["tidy.duplicates"].flag ?? true
        moveDates = s["tidy.move_dates"].flag ?? true; separator = s["tidy.separator"].str ?? "auto"; stray = s["tidy.stray"].flag ?? false; strayMethod = s["tidy.stray_method"].str ?? "names"
        strayThreshold = s["tidy.stray_threshold"].num ?? 0.25; titles = s["tidy.titles"].flag ?? false; depth = s["tidy.depth"].int ?? 0; dupFolder = s["tidy.dup_folder"].str ?? "_Duplicates"
        // A saved setting can never start a run that removes files: Trash is chosen for one run, permanent only in the helper.
        identical = "consolidate"
        sensitive = s["tidy.sensitive"].flag ?? true; sensitiveAI = s["tidy.sensitive_ai"].flag ?? false; sensitiveModel = s["tidy.sensitive_model"].text
        sensitiveAIOther = s["tidy.sensitive_ai_other"].flag ?? false; sensitiveAIMin = s["tidy.sensitive_ai_min"].num ?? 0.8
        if !s["cluster.embed_model"].text.isEmpty { embedModel = s["cluster.embed_model"].text }
    }
    func validate() throws {
        func no(_ m: String) -> NestoraError { NestoraError(.invalid, m) }
        if TidyNames.separators[separator] == nil { throw no("The separator must be auto, space, dash or underscore.") }
        if depth < 0 { throw no("The depth must be 0 (all levels) or a positive number.") }
        if !["names", "embed"].contains(strayMethod) { throw no("The stray method must be 'names' (no model) or 'embed' (a local embedding model).") }
        if !["consolidate", "trash", "permanent"].contains(identical) { throw no("Identical files: choose consolidate (default), trash or permanent.") }
        if dupFolder.isEmpty || dupFolder.contains("/") || dupFolder.hasPrefix(".") { throw no("The duplicates folder must be one plain folder name, for example _Duplicates.") }
        for v in [strayThreshold, strayEmbedThreshold, sensitiveMin, sensitiveAIMin] where !(0...1 ~= v) { throw no("Confidence limits must be between 0 and 1.") }
        if sensitiveAI, !sensitive { throw no("The sensitive-file classifier needs sensitive-file detection on.") }
    }
}

/// Hashes and model answers from earlier runs, kept in the folder's own .dirlume state. No matched text is ever stored.
final class WorkCache {
    private let db: Database?
    init(_ root: String) {
        let p = "\(root)/\(stateDir)/deep-cache.sqlite"
        try? FS.mkdirs(p.parentRel, mode: 0o700)
        db = try? Database(p)
        FS.chmod(p, 0o600)
        _ = try? db?.run("CREATE TABLE IF NOT EXISTS c (k TEXT PRIMARY KEY, v TEXT, used REAL)")
    }
    static func key(_ sha: String, _ stage: String, _ model: String = "", _ version: String = "1") -> String { "\(sha):\(stage):\(model):\(version)" }
    func get(_ k: String) -> JSON? { (try? db?.run("SELECT v FROM c WHERE k = ?", [.text(k)]))?.first?[0].string.flatMap { try? JSON.parse($0) } }
    func put(_ k: String, _ v: JSON) { _ = try? db?.run("INSERT OR REPLACE INTO c VALUES (?, ?, ?)", [.text(k), .text(v.canonical), .real(Date().timeIntervalSince1970)]) }
    func sha(_ root: String, _ rel: String, _ size: Int, _ mtimeNs: Int) throws -> String {
        let k = WorkCache.key("path:\(rel):\(size):\(mtimeNs)", "sha256")
        if let h = get(k)?.str, h.count == 64 { return h }
        let h = try Hash.file(root + "/" + rel)
        put(k, .string(h))
        return h
    }
    func read(_ root: String, _ rel: String, _ ext: String, _ size: Int, _ sha: String, ocr: Bool) -> (text: String, meta: JSON) {
        let k = WorkCache.key(sha, ocr ? "text-ocr" : "text", ext, "nestora-2")
        if let c = get(k), let t = c["text"].str { return (t, c["meta"]) }
        let r = Extract.extract(root + "/" + rel, ext: ext, size: size, ocr: ocr)
        put(k, ["text": .string(r.text), "meta": r.meta])
        return r
    }
    func text(_ root: String, _ rel: String, _ ext: String, _ size: Int, _ sha: String, ocr: Bool) -> String { read(root, rel, ext, size, sha, ocr: ocr).text }
}

public enum Tidy {
    static let junk: Set = [".ds_store", "thumbs.db", "ehthumbs.db", "desktop.ini", ".localized", "icon\r", ".directory"]
    static let bundleExt = Set("app bundle photoslibrary musiclibrary pages numbers key rtfd band logicx fcpbundle imovielibrary framework plugin kext xcodeproj xcworkspace playground scriptd lpdf sparsebundle dmgpart".split(separator: " ").map(String.init))
    static func isJunk(_ n: String) -> Bool {
        let l = n.lowercased()
        return junk.contains(l) || n.hasPrefix("~$") || n.hasPrefix("._") || [".tmp", ".crdownload", ".part"].contains(where: l.hasSuffix) || (n.hasPrefix(".~lock.") && n.hasSuffix("#"))
    }
    static func inScope(_ rel: String, _ only: [String]) -> Bool { only.isEmpty || only.contains { rel.lowercased().isUnder($0.lowercased()) } }
    static func leads(_ rel: String, _ only: [String]) -> Bool { only.isEmpty || only.contains { let o = $0.lowercased(), l = rel.lowercased(); return o.isUnder(l) || l.isUnder(o) } }

    struct Entry { var rel: String, size = 0, mtimeNs = 0, isDir = false
        var name: String { rel.baseName }; var parent: String { rel.parentRel } }

    public static func scan(_ rootIn: String, _ cfgIn: TidyConfig = TidyConfig(), settings: Settings? = nil, op: Operation = Operation("tidy"), log: ActivityLog? = nil,
                            titleFn: ((String, String) throws -> (String, Double))? = nil, sensitiveFn: ((String) throws -> SensitiveHit?)? = nil) throws -> ReviewPlan {
        let cfg = cfgIn
        try cfg.validate()
        let root = try PathCheck.check(rootIn, .root, mustExist: true), t0 = Date()
        let only = cfg.only.map { $0.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { $0 != "." }.joined(separator: "/") }.filter { !$0.isEmpty }
        for o in only where !FS.isDir(root + "/" + o) { throw NestoraError(.missing, "'\(o)' is not a folder inside \(root.baseName).") }

        // 1. Walk
        op.begin("Reading the folder")
        let units = Set(Projects.detectUnits(root).map(\.rel))
        var files: [Entry] = [], dirs: [Entry] = [], folders: [String] = [], allDirs: [String] = [], junkFiles: [String] = [], skipped: [JSON] = [], dots: [Entry] = []
        var nonempty = Set<String>(), namesIn: [String: Set<String>] = [:]
        func level(_ rel: String) -> Int { rel.isEmpty ? 0 : rel.filter { $0 == "/" }.count + 1 }
        try FS.walk(root) { dir, dn, fn in
            try op.check()
            namesIn[dir] = Set((dn + fn).map { $0.lowercased() })
            var keep: [String] = []
            for d in pySorted(dn) {
                let rel = joinPath(dir, d)
                if d == stateDir || FS.isLink(root + "/" + rel) { continue }
                if d.hasPrefix(".") || (dir.isEmpty && (d == cfg.dupFolder || d == Sensitive.folder)) { nonempty.insert(dir); continue }
                folders.append(rel)
                let here = inScope(rel, only) && (cfg.depth == 0 || level(rel) <= cfg.depth)
                if units.contains(rel) || bundleExt.contains(d.contains(".") ? d.rpart(".").tail.lowercased() : "") {
                    nonempty.insert(dir); nonempty.insert(rel)
                    if here { dirs.append(Entry(rel: rel, isDir: true)) }
                    continue
                }
                if !leads(rel, only) { nonempty.insert(dir); continue }
                allDirs.append(rel)
                if here { dirs.append(Entry(rel: rel, isDir: true)) }
                if cfg.depth > 0, level(rel) >= cfg.depth { nonempty.insert(rel); continue }
                keep.append(d)
            }
            dn = keep
            for n in pySorted(fn) {
                let rel = joinPath(dir, n)
                guard let st = FS.lstat(root + "/" + rel) else { continue }
                if isJunk(n) { if inScope(rel, only) { junkFiles.append(rel) }; continue }
                nonempty.insert(dir)
                if !inScope(rel, only) || !st.isFile { continue }
                let why = Scanner.placeholder(n, st)
                if !why.isEmpty { skipped.append(["src": .string(rel), "reason": .string(why)]); continue }
                let e = Entry(rel: rel, size: st.size, mtimeNs: st.mtimeNs)
                if n.hasPrefix(".") { if cfg.sensitive, !Sensitive.nameHits(n).isEmpty { dots.append(e) }; continue }
                files.append(e)
            }
        }
        var hasFiles = nonempty
        for r in nonempty { for p in r.pathPrefixes { hasFiles.insert(p) }; hasFiles.insert("") }
        var empty = pySorted(allDirs.filter { !hasFiles.contains($0) && inScope($0, only) })
        let allFiles = files
        if let w = cfg.files { files = files.filter { w.contains($0.rel) }; dots = dots.filter { w.contains($0.rel) }; junkFiles = junkFiles.filter(w.contains); empty = [] }
        if let w = cfg.dirs { dirs = dirs.filter { w.contains($0.rel) } }

        // 2. Shared state for all passes
        let cache = WorkCache(root)
        var items: [PlanItem] = [], unfixable: [JSON] = [], nameTaken: [JSON] = [], warnings: [String] = [], issues = Counter(), good = 0
        var claimed: [String: Set<String>] = [:], movedOut = Set<String>(), passes: [String: String] = [:], report: JSON = [:]
        func add(_ e: Entry, _ folder: String, _ nameIn: String, _ change: String, _ whyIn: String, source: String = "rules", conf: Double = 1, whyPara: String = "", action: String = "", keeper: String = "", group: String = "", sha: String = "", sensitive: String = "") throws -> Bool {
            var name = nameIn, why = whyIn, wp = whyPara
            if action.isEmpty, sensitive.isEmpty, TidyNames.leadingDate(TidyNames.splitExt(name, isDir: e.isDir).stem) != nil {
                let fixed = cfg.moveDates ? TidyNames.moveDateToEnd(name, isDir: e.isDir) : name
                if TidyNames.leadingDate(TidyNames.splitExt(fixed, isDir: e.isDir).stem) != nil {
                    unfixable.append(["src": .string(e.rel), "issues": ["leading-date"], "why": .string("\(change): the name would start with a date, and moving a leading date to the end is off")])
                    return false
                }
                name = fixed; why += "; leading date moved to the end"
                if !wp.isEmpty { wp += "; leading date moved to the end" }
            }
            var i = PlanItem()
            i.id = String(format: "t%04d", items.count + 1); i.src = e.rel; i.oldName = e.name; i.para = folder; i.name = name; i.source = source; i.change = change
            if e.isDir { let d = Projects.digest(root + "/" + e.rel); (i.sha256, i.files, i.size) = (d.sha, d.files, d.size); i.kind = "dir" }
            else { i.sha256 = sha.isEmpty ? try cache.sha(root, e.rel, e.size, e.mtimeNs) : sha; i.size = e.size; i.ext = TidyNames.splitExt(e.name).ext }
            i.confPara = change == "stray" ? conf : 1; i.confSubfolder = 1; i.confName = change == "stray" ? 1 : conf
            i.whyPara = wp; i.whyName = why; i.action = action; i.keeper = keeper; i.group = group; i.sensitive = sensitive
            items.append(i)
            if action.isEmpty { claimed[folder, default: []].insert(name.lowercased()) }
            return true
        }
        func fresh(_ rel: String) -> Entry? { FS.lstat(root + "/" + rel).map { Entry(rel: rel, size: $0.size, mtimeNs: $0.mtimeNs) } }

        // 3. Sensitive files
        var sens: [String: SensitiveHit] = [:], weak: [String: SensitiveHit] = [:], extraDirs = Set<String>(), sensDup = 0, weakGroups = 0
        var aiAsked = 0, aiCached = 0, aiFound = 0, aiOnly = Counter(), aiWhy = Counter(), inProject = Counter(), aiModel = ""
        func addSensitive(_ e: Entry, _ h: SensitiveHit, _ why: String? = nil) throws {
            let folder = joinPath(Sensitive.folder, h.category, e.parent), reason = why ?? h.why
            extraDirs.formUnion(folder.pathPrefixes)
            _ = try add(e, folder, e.name, "sensitive", reason, conf: h.confidence, whyPara: reason + "; moved into \(Sensitive.folder)/\(h.category) (undoable; never deleted)", sensitive: h.category)
            sens[e.rel] = h; movedOut.insert(e.rel)
        }
        if cfg.sensitive {
            op.begin("Looking for sensitive files", files.count + dots.count)
            for e in files + dots {
                try op.check()
                if let h = Sensitive.detect(root + "/" + e.rel, name: e.name, rel: e.rel), h.confidence >= cfg.sensitiveMin { if h.strong { try addSensitive(e, h) } else { weak[e.rel] = h } }
                op.step(e.rel)
            }
            if cfg.sensitiveAI {
                var server: ModelServer?
                if sensitiveFn == nil { do { server = try ModelServer.connect(settings ?? Settings(), model: cfg.sensitiveModel, op: op, log: log); aiModel = server!.model } catch { warnings.append("Sensitive-file classifier: \(describe(error))") } } else { aiModel = "test" }
                let ask: ((String) throws -> SensitiveHit?)? = sensitiveFn ?? server.map { s in { try Sensitive.classify($0, s, s.model) } }
                if let ask {
                    let cand = files.filter { sens[$0.rel] == nil && weak[$0.rel] == nil && Sensitive.aiExt.contains(TidyNames.splitExt($0.name).ext.lowercased()) && 1...52_428_800 ~= $0.size }.prefix(max(0, cfg.sensitiveAIMax))
                    op.begin("Asking the local classifier", cand.count)
                    var fails = 0
                    for e in cand {
                        try op.check()
                        let sha = try cache.sha(root, e.rel, e.size, e.mtimeNs), k = WorkCache.key(sha, "sensitive-ai", aiModel, "nestora-2")
                        var h: SensitiveHit?
                        // A saved model answer is used again. A saved rule match is not: today's rules decide.
                        if let c = cache.get(k), c["rule"].text == "local-classifier" {
                            aiCached += 1
                            if c["category"].text != "none" { h = SensitiveHit(category: c["category"].text, rule: "local-classifier", confidence: c["confidence"].num ?? 0, reason: "ai_classifier") }
                        } else {
                            let text = Extract.extract(root + "/" + e.rel, ext: TidyNames.splitExt(e.name).ext.lowercased(), size: e.size).text
                            if text.trimmed.clen < 80 { op.step(e.rel); continue }
                            // Text taken out of a PDF or Office file goes through the rules first. The model is asked only if they find nothing.
                            h = Sensitive.best(Sensitive.contextualize(Sensitive.textHits(text, e.name), e.name, e.rel))
                            if let r = h, !r.strong { if r.confidence >= cfg.sensitiveMin { weak[e.rel] = r }; op.step(e.rel); continue }
                            if (h?.confidence ?? 0) < cfg.sensitiveMin {
                                do { h = try ask(text); aiAsked += 1 } catch let x as NestoraError where x.kind == .model {
                                    fails += 1
                                    if fails == 1 { warnings.append("Sensitive-file classifier: \(x.message)") }
                                    if fails >= 3, aiAsked == 0 { warnings.append("Stopped asking the sensitive-file classifier: it did not answer."); break }
                                    continue
                                }
                            }
                            cache.put(k, ["category": .string(h?.category ?? "none"), "confidence": .double(h?.confidence ?? 0), "rule": .string(h?.rule ?? "local-classifier")])
                        }
                        op.step(e.rel)
                        guard let h, h.confidence >= cfg.sensitiveMin else { continue }
                        let model = h.rule == "local-classifier"
                        if model, h.category == "Other", !cfg.sensitiveAIOther { aiOnly.add(h.category); aiWhy.add("ai_other"); continue }
                        if model, h.confidence < cfg.sensitiveAIMin { aiOnly.add(h.category); aiWhy.add("ai_low_confidence"); continue }
                        if model { aiFound += 1 }
                        try addSensitive(e, h)
                    }
                    server?.finish()
                }
            }
            for u in pySorted(units) where leads(u, only) || inScope(u, only) {
                var n = 0
                try FS.walk(root + "/" + u) { dir, dn, fn in
                    try op.check()
                    dn = dn.filter { !Projects.skipInUnit.contains($0) && !Sensitive.vendorDirs.contains($0) && $0 != stateDir && !FS.isLink("\(root)/\(u)/\(joinPath(dir, $0))") }
                    for f in fn where n < 2000 && Sensitive.context(f) != "skip" {
                        n += 1
                        if let h = Sensitive.detect("\(root)/\(u)/\(joinPath(dir, f))", name: f, inProject: true), h.confidence >= cfg.sensitiveMin { inProject.add(h.category) }
                    }
                }
            }
        }

        // 4. Identical files
        var dupGroups = 0
        if cfg.duplicates {
            op.begin("Comparing identical files")
            let res = try Identical.scan(root, only: only, depth: cfg.depth, copies: cfg.dupFolder, shaOf: { try cache.sha(root, $0.rel, $0.size, $0.mtimeNs) }, units: units, op: op)
            var special = Set<String>()
            for g in res.groups {
                if let hot = g.members.first(where: { sens[$0] != nil }) {
                    special.insert(g.id)
                    for r in g.members where sens[r] == nil && !g.project.contains(r) {
                        guard let e = fresh(r) else { continue }
                        weak[r] = nil
                        try addSensitive(e, SensitiveHit(category: sens[hot]!.category, rule: "identical-copy", confidence: sens[hot]!.confidence), "sensitive (\(sens[hot]!.category)): identical copy of a sensitive file; never deleted")
                        sensDup += 1
                    }
                    continue
                }
                if g.reportOnly { continue }
                if g.members.contains(where: { weak[$0] != nil }) { weakGroups += 1; special.insert(g.id); continue }
                dupGroups += 1
                for r in g.extras {
                    guard let e = fresh(r) else { continue }
                    let why = "identical (SHA-256) to \(g.keeper); keeper: \(g.reason)"
                    if cfg.identical == "consolidate" {
                        let folder = joinPath(cfg.dupFolder, e.parent)
                        if try !add(e, folder, e.name, "identical", why, whyPara: why + "; moved into \(cfg.dupFolder)", keeper: g.keeper, group: g.id, sha: g.sha256) { continue }
                        extraDirs.formUnion(folder.pathPrefixes)
                    } else {
                        let t = cfg.identical == "trash"
                        _ = try add(e, "", e.name, "identical", why, whyPara: why + (t ? "; sent to the Trash (restorable)" : "; PERMANENTLY deleted (no undo)"), action: t ? "trash" : "delete", keeper: g.keeper, group: g.id, sha: g.sha256)
                    }
                    movedOut.insert(r)
                }
            }
            let kept = res.groups.filter { !special.contains($0.id) && !$0.reportOnly }
            var tot = res.totals
            if !special.isEmpty { tot["groups"] = kept.count; tot["extras"] = kept.reduce(0) { $0 + $1.extras.count }; tot["bytes"] = kept.reduce(0) { $0 + $1.reclaim }; tot["sensitive_groups"] = special.count }
            report["identical"] = ["mode": .string(cfg.identical), "folder": .string(cfg.dupFolder), "totals": .counts(tot), "projects": .strs(pySorted(units)), "groups": .array(res.groups.map { g in
                var j: JSON = ["id": .string(g.id), "sha256": .string(g.sha256), "size": .int(g.size), "members": .strs(g.members), "keeper": .string(g.keeper), "reason": .string(g.reason), "project": .strs(g.project), "report_only": .bool(g.reportOnly)]
                if special.contains(g.id) { j["sensitive"] = true }
                return j
            })]
            if cfg.files == nil { report["zero_byte"] = .strs(res.zeroByte) }
            if cfg.part.isEmpty || cfg.part == "dupes" || (only.isEmpty && cfg.files == nil) { try Identical.saveIndex(root, res, only: only, depth: cfg.depth) }
        }
        folders += pySorted(extraDirs.subtracting(folders))

        // 5. Names
        op.begin("Checking names", files.count + dirs.count)
        var needTitle: [(Entry, NameCheck)] = []
        for e in (cfg.renameFiles ? files : []) + (cfg.renameFolders ? dirs : []) {
            try op.check()
            op.step(e.rel)
            if movedOut.contains(e.rel) { continue }
            let c = TidyNames.check(e.name, isDir: e.isDir, moveDates: cfg.moveDates)
            if !c.bad { good += 1; continue }
            for i in c.issues { issues.add(i) }
            if c.needsTitle {
                if weak[e.rel] != nil { unfixable.append(["src": .string(e.rel), "issues": .strs(c.issues), "why": "possible sensitive file (listed only)"]) } else { needTitle.append((e, c)) }
                continue
            }
            if c.new.isEmpty { unfixable.append(["src": .string(e.rel), "issues": .strs(c.issues)]); continue }
            let low = c.new.lowercased()
            if low != e.name.lowercased(), (namesIn[e.parent]?.contains(low) ?? false) || (claimed[e.parent]?.contains(low) ?? false) { nameTaken.append(["src": .string(e.rel), "wanted": .string(c.new)]); continue }
            _ = try add(e, e.parent, c.new, e.isDir ? "folder" : "rename", c.reason)
        }
        passes["names"] = "ran (\(good) good names left alone)"
        passes["sensitive"] = cfg.sensitive ? "ran (\(sens.count) files\(cfg.sensitiveAI ? ", local classifier" : ""))" : "off"
        passes["identical"] = cfg.duplicates ? "ran (\(cfg.identical))" : "off"

        // 6. Optional titles from a local model
        let safe = allFiles.filter { sens[$0.rel] == nil && weak[$0.rel] == nil }
        var ask = titleFn, titler: ModelServer?, titled = 0, tmodel = "model"
        if cfg.titles, !needTitle.isEmpty, ask == nil {
            do { let s = try ModelServer.connect(settings ?? Settings(), model: (settings ?? Settings())["deep.chat_model"].text, op: op, log: log); s.context = 2048; titler = s; tmodel = s.model; ask = { try Assistant.title(s, $0, $1) } }
            catch { warnings.append("Titles: \(describe(error))") }
        }
        if cfg.titles, let ask {
            op.begin("Asking for titles", needTitle.count)
            var fails = 0, stopped = false
            for (e, c) in needTitle {
                try op.check()
                let ext = e.isDir ? "" : TidyNames.splitExt(e.name).ext
                func give(_ w: String = "") { var j: JSON = ["src": .string(e.rel), "issues": .strs(c.issues)]; if !w.isEmpty { j["why"] = .string(w) }; unfixable.append(j) }
                if stopped { give(); continue }
                let sha: String, text: String
                if e.isDir {
                    let inside = pySorted(safe.filter { $0.rel.hasPrefix(e.rel + "/") }.map(\.name)).prefix(40)
                    text = inside.isEmpty ? "" : "This is a FOLDER. Name it after what it holds. It contains: " + inside.joined(separator: "; ")
                    sha = Projects.digest(root + "/" + e.rel).sha
                } else { sha = try cache.sha(root, e.rel, e.size, e.mtimeNs); text = cache.text(root, e.rel, ext.lowercased(), e.size, sha, ocr: cfg.ocr) }
                if text.trimmed.count < 40 { give("no text to title from"); continue }
                let k = WorkCache.key(sha, "title", tmodel)
                var t: (String, Double)
                if let h = cache.get(k) { t = (h["title"].text, h["confidence"].num ?? 0) } else {
                    do { t = try ask(e.name, text); cache.put(k, ["title": .string(t.0), "confidence": .double(t.1)]) } catch let x as NestoraError where x.kind == .model || x.kind == .invalid {
                        fails += 1
                        if fails == 1 { warnings.append("Titles: \(x.message)") }
                        give()
                        if fails >= 3, titled == 0 { stopped = true; warnings.append("Stopped asking for titles; the rest are listed.") }
                        continue
                    }
                }
                let name = TidyNames.titled(t.0, c, ext: ext, separator: cfg.separator, isDir: e.isDir), low = name.lowercased()
                if name.isEmpty || namesIn[e.parent]?.contains(low) == true || claimed[e.parent]?.contains(low) == true { give(); continue }
                _ = try add(e, e.parent, name, e.isDir ? "folder" : "rename", "\(c.reason); title suggested by \(tmodel)", source: "model", conf: t.1)
                titled += 1
                op.step(e.rel)
            }
            titler?.finish()
            passes["titles"] = "ran (\(titled) titles)"
        } else {
            for (e, c) in needTitle { unfixable.append(["src": .string(e.rel), "issues": .strs(c.issues)]) }
            passes["titles"] = needTitle.isEmpty ? "not needed" : "off (camera and default names are listed)"
        }

        // 7. Optional stray suggestions
        if cfg.stray {
            op.begin("Looking for stray files")
            var src: [String: Int] = [:]
            for (n, i) in items.enumerated() { src[i.src] = n }
            let cand = files.filter { !movedOut.contains($0.rel) && weak[$0.rel] == nil && (src[$0.rel].map { items[$0].change == "rename" } ?? true) }
            let targets = folders.filter { !$0.isUnder(cfg.dupFolder) && !$0.isUnder(Sensitive.folder) && !units.contains($0) }
            var found: [(Entry, String, Double, String)] = []
            if cfg.strayMethod == "embed" {
                do {
                    let s = try ModelServer.connect(settings ?? Settings(), model: cfg.embedModel, op: op, log: log)
                    if !ModelServer.has(cfg.embedModel, [s.model]) { throw NestoraError(.model, "\(cfg.embedModel) is not installed.") }
                    found = try Stray.byMeaning(cand, targets, safe, cfg, op: op) { e in
                        let sha = try cache.sha(root, e.rel, e.size, e.mtimeNs)
                        return "File: \(TidyNames.splitExt(e.name).stem)\n" + cache.text(root, e.rel, TidyNames.splitExt(e.name).ext.lowercased(), e.size, sha, ocr: cfg.ocr).cprefix(600)
                    } embed: { try s.embed($0, model: s.model) }
                    s.finish()
                } catch let e as NestoraError where e.kind == .model { warnings.append("Stray suggestions by meaning: \(e.message) No stray suggestions this run.") }
            } else { found = Stray.byName(cand, targets, cfg) }
            var n = 0
            for (e, folder, score, why) in found {
                let name = src[e.rel].map { items[$0].name } ?? e.name, low = name.lowercased()
                if namesIn[folder]?.contains(low) == true || claimed[folder]?.contains(low) == true { continue }
                if let k = src[e.rel] {
                    claimed[items[k].para]?.remove(items[k].name.lowercased())
                    items[k].para = folder; items[k].change = "stray"; items[k].whyPara = why; items[k].confPara = score
                    claimed[folder, default: []].insert(low)
                } else if try !add(e, folder, e.name, "stray", "name kept", source: "stray", conf: score, whyPara: why) { continue }
                n += 1
            }
            passes["stray"] = "ran (\(n) suggestions)"
        } else { passes["stray"] = "off" }

        // 8. The plan
        let plan = ReviewPlan(root: root, targets: ParaTargets(buckets: [""] + pySorted(Set(folders)), source: "tidy"))
        report["junk"] = .strs(junkFiles); report["empty"] = .strs(empty); report["unfixable"] = .array(unfixable); report["name_taken"] = .array(nameTaken)
        report["dup_groups"] = .int(dupGroups); report["scope"] = ["only": .strs(only), "depth": .int(cfg.depth)]
        if cfg.sensitive {
            func reasons(_ h: [SensitiveHit]) -> JSON { .object(Dictionary(uniqueKeysWithValues: Counter(h.map(\.code)).mostCommon.map { ($0.0, JSON.int($0.1)) })) }
            func tally(_ c: Counter) -> JSON { .object(Dictionary(uniqueKeysWithValues: c.mostCommon.map { ($0.0, JSON.int($0.1)) })) }
            var listed = Counter(weak.values.map(\.code)) // every reason for listing a file without proposing it
            for k in aiWhy.keys { listed.add(k, aiWhy[k]) }
            if !inProject.isEmpty { listed.add("in_project", inProject.total) }
            report["sensitive"] = ["folder": .string(Sensitive.folder), "files": .strs(pySorted(sens.keys)), "report_only": tally(inProject), "duplicates": .int(sensDup),
                "weak": tally(Counter(weak.values.map(\.category))), "weak_files": .array(pySorted(weak.keys).map { ["src": .string($0), "category": .string(weak[$0]!.category), "reason": .string(weak[$0]!.code)] }),
                "proposed_by_reason": reasons(Array(sens.values)), "report_only_by_reason": tally(listed), "ai_report_only": tally(aiOnly),
                "ai": cfg.sensitiveAI ? ["asked": .int(aiAsked), "cached": .int(aiCached), "found": .int(aiFound), "report_only": .int(aiOnly.total), "min": .double(cfg.sensitiveAIMin), "other": .bool(cfg.sensitiveAIOther), "model": .string(aiModel)] : [:]]
            if weakGroups > 0 { report["sensitive"]["weak_groups"] = .int(weakGroups) }
        }
        if !cfg.part.isEmpty { report["partition"] = .string(cfg.part) }
        plan.items = items; plan.skipped = skipped; plan.threshold = cfg.stray && cfg.strayMethod == "embed" ? cfg.strayEmbedThreshold : cfg.strayThreshold; plan.passes = passes
        plan.stats = ["files": .int(files.count), "dirs": .int(dirs.count), "good_names": .int(good), "issues": .object(Dictionary(uniqueKeysWithValues: issues.mostCommon.map { ($0.0, JSON.int($0.1)) })), "seconds": .double(pyRound(Date().timeIntervalSince(t0), 1))]
        plan.warnings = warnings; plan.mode = "tidy"; plan.report = report; plan.identical = cfg.duplicates ? cfg.identical : ""
        _ = Protector.lockPlan(plan)
        return plan
    }
}

/// Suggests a nearby folder for a file that fits it clearly better than where it is now.
enum Stray {
    typealias Found = (Tidy.Entry, String, Double, String)
    private static let sep = Rx(#"[_\-.]+"#)
    static func words(_ s: String) -> [String] { Cluster.tokens(sep.sub(s, " ")) }
    static func candidates(_ e: Tidy.Entry, _ kids: [String: [String]]) -> [String] {
        (kids[e.parent] ?? []) + (e.parent.isEmpty ? [] : (kids[e.parent.parentRel] ?? []).filter { $0 != e.parent })
    }
    private static func best(_ s: [(Double, String)]) -> [(Double, String)] { s.sorted { $0.0 == $1.0 ? cpLess($1.1, $0.1) : $0.0 > $1.0 } }
    /// Quotes a name the way Dirlume does, also when it holds an apostrophe.
    private static func quoted(_ s: String) -> String {
        let q = s.contains("'") && !s.contains("\"") ? "\"" : "'"
        return q + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: q == "'" ? "'" : "\u{0}", with: "\\'") + q
    }
    static func byName(_ files: [Tidy.Entry], _ folders: [String], _ cfg: TidyConfig) -> [Found] {
        let kids = Dictionary(grouping: folders, by: \.parentRel)
        var docs: [String: [String]] = [:]
        for d in folders { let w = words(d.baseName); docs[d] = w + w + w + files.lazy.filter { $0.parent.isUnder(d) }.prefix(300).flatMap { words(TidyNames.splitExt($0.name).stem) } }
        var df = Counter()
        for t in docs.values { for x in Set(t) { df.add(x) } }
        let n = Double(max(1, docs.count))
        func vec(_ t: [String]) -> [String: Double] {
            let tf = Counter(t)
            let v = Dictionary(uniqueKeysWithValues: tf.keys.map { ($0, (1 + log(Double(tf[$0]))) * (log((1 + n) / (1 + Double(df[$0]))) + 1)) })
            let norm = sqrt(v.values.reduce(0) { $0 + $1 * $1 })
            return norm == 0 ? v : v.mapValues { $0 / norm }
        }
        let pv = docs.mapValues(vec)
        return files.compactMap { f in
            let own = words(TidyNames.splitExt(f.name).stem), c = candidates(f, kids)
            if own.isEmpty || c.isEmpty { return nil }
            let fv = vec(own), score = { (d: String) in fv.reduce(0) { $0 + $1.value * (pv[d]?[$1.key] ?? 0) } }
            let here = f.parent.isEmpty ? 0 : score(f.parent), (top, folder) = best(c.map { (score($0), $0) })[0]
            guard top >= cfg.strayThreshold, top - here >= cfg.strayMargin else { return nil }
            var shared: [String] = []
            for t in own where docs[folder]!.contains(t) && !shared.contains(t) && shared.count < 4 { shared.append(t) }
            return (f, folder, pyRound(min(top, 1), 2), "name shares \(shared.isEmpty ? "words" : shared.map(quoted).joined(separator: ", ")) with \(quoted(folder.baseName)) (score \(fixed(top, 2)), here \(fixed(here, 2)))")
        }
    }
    static func byMeaning(_ files: [Tidy.Entry], _ folders: [String], _ all: [Tidy.Entry], _ cfg: TidyConfig, op: Operation, text: (Tidy.Entry) throws -> String, embed: ([String]) throws -> [[Double]]) throws -> [Found] {
        func unit(_ v: [Double]) -> [Double] { let n = sqrt(v.reduce(0) { $0 + $1 * $1 }); return n == 0 ? v : v.map { $0 / n } }
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
        let kids = Dictionary(grouping: folders, by: \.parentRel), jobs = files.map { ($0, candidates($0, kids)) }.filter { !$0.1.isEmpty }
        if jobs.isEmpty { return [] }
        let fold = pySorted(Set(jobs.flatMap { $0.1 + ($0.0.parent.isEmpty ? [] : [$0.0.parent]) }))
        let prof = Dictionary(uniqueKeysWithValues: zip(fold, try embed(fold.map { d in "Folder: \(d.baseName)\nContains: " + all.lazy.filter { $0.parent.isUnder(d) }.prefix(40).map { TidyNames.splitExt($0.name).stem }.joined(separator: "; ") }).map(unit)))
        var vec: [String: [Double]] = [:]
        for i in stride(from: 0, to: files.count, by: 32) { try op.check(); let c = Array(files[i..<min(i + 32, files.count)]); for (f, v) in zip(c, try embed(try c.map(text))) { vec[f.rel] = unit(v) } }
        var sums: [String: ([Double], Int)] = [:]
        for f in files { for d in fold where f.parent.isUnder(d) { let v = vec[f.rel]!, s = sums[d]; sums[d] = (s.map { zip($0.0, v).map(+) } ?? v, (s?.1 ?? 0) + 1) } }
        func folderVec(_ d: String, without f: Tidy.Entry) -> [Double] {
            guard var (s, n) = sums[d] else { return prof[d]! }
            if f.parent.isUnder(d) { s = zip(s, vec[f.rel]!).map(-); n -= 1 }
            return n <= 0 ? prof[d]! : unit(zip(prof[d]!, unit(s)).map(+))
        }
        return jobs.compactMap { f, c in
            let v = vec[f.rel]!, here = f.parent.isEmpty || prof[f.parent] == nil ? 0 : dot(v, folderVec(f.parent, without: f)), ranked = best(c.map { (dot(v, folderVec($0, without: f)), $0) }), (top, folder) = ranked[0]
            guard top >= cfg.strayEmbedThreshold, top - here >= cfg.strayEmbedMargin else { return nil }
            let second = ranked.count > 1 ? "; next best \(quoted(ranked[1].1.baseName)) \(fixed(ranked[1].0, 2))" : ""
            return (f, folder, pyRound(min(top, 1), 2), "content is closest to \(quoted(folder.baseName)) (similarity \(fixed(top, 2)); \(f.parent.isEmpty ? "loose file" : "current folder \(fixed(here, 2))")\(second))")
        }
    }
}
