// One open folder: its scan, facts, proposals and plan. The window and the command-line helper both work through this.
import Foundation

public final class Workspace: @unchecked Sendable {
    public static let algorithms = [("rules", "Rules (keywords, paths, dates)"), ("llm", "Local model decides every file"), ("hybrid", "Rules, with the local model where it is confident"), ("tfidf", "Content clusters (TF-IDF + k-means)"),
                                    ("agglomerative", "Content clusters (TF-IDF + agglomerative)"), ("embed", "Embedding clusters (local model)"), ("date", "Date events (gap clustering)")]
    static let clusterers: Set = ["tfidf", "agglomerative", "embed", "date"]
    public let root: String, settings: Settings, log: ActivityLog
    public var tree: Tree?, facts: [String: Facts] = [:], ruleFacts: [String: Facts] = [:], modelFacts: [String: Facts] = [:]
    public var strategies: [Strategy] = [], proposals: [Proposal] = [], selected: String?, plan: ReviewPlan?, rules: [UserRule] = [], algorithm = "hybrid", notes: [String] = []
    public let aiBudget: AIBudgetManager
    public let aiCache: AIResultCache?
    public var conflictPolicy: ConflictPolicy { get { ConflictPolicy.parse(settings["conflict_policy"].text) } set { settings.set("conflict_policy", .string(newValue.rawValue)) } }
    public init(_ root: String, settings: Settings = Settings(), log: ActivityLog = ActivityLog()) throws {
        self.root = try PathCheck.check(root, .root, mustExist: true); self.settings = settings; self.log = log
        self.aiBudget = AIBudgetManager(config: AIBudgetConfig.from(settings))
        self.aiCache = try? AIResultCache()
        rules = settings["rules"].arr.compactMap { try? UserRule(json: $0) }
        algorithm = settings["algorithm"].str ?? "hybrid"
    }
    private func need() throws -> Tree { guard let t = tree else { throw NestoraError(.invalid, "Scan the folder first.") }; return t }
    public func model(_ op: Operation? = nil) throws -> ModelServer { try ModelServer.connect(settings, op: op, log: log) }

    @discardableResult
    public func scan(_ op: Operation = Operation("scan"), config: ScanConfig? = nil) throws -> Tree {
        let t = try Scanner.scan(root, config ?? ScanConfig(settings: settings), op: op, log: log, previous: tree)
        let tags = Dictionary((tree?.files ?? []).map { ($0.rel, facts[$0.id]?.tags ?? []) }, uniquingKeysWith: { a, _ in a })
        var f = FactRules.analyse(t)
        for x in t.files { if let g = tags[x.rel], !g.isEmpty { f[x.id]!.tags = g } }
        tree = t; ruleFacts = f; facts = f; modelFacts = [:]; proposals = []; selected = nil
        strategies = try Strategies.rank(t, f).list
        log.add(.info, t.note)
        return t
    }
    /// Asks the local model to rate the strategies. Only runs when you ask for it.
    public func rankWithModel(_ op: Operation = Operation("rank")) throws {
        let t = try need(), m: ModelServer
        do { m = try model(op) } catch let e as NestoraError where e.kind == .model { // still ranked, by rules, and said so
            strategies = try Strategies.rank(t, facts, op: op).list; notes = [e.message]; log.add(.warn, e.message); return
        }
        defer { m.finish() }
        let r = try Strategies.rank(t, facts, model: m, op: op)
        strategies = r.list; notes = r.notes + [m.note]
    }
    public func analyseWithModel(_ op: Operation = Operation("analyse")) throws -> [String] {
        let t = try need(), m = try model(op)
        defer { m.finish() }
        op.begin("Asking the local model", t.files.count)
        aiBudget.config = AIBudgetConfig.from(settings); aiBudget.beginRun()
        let (f, e) = try Assistant.enrich(m, t.files, ruleFacts, batch: settings["llm.batch"].int ?? 12, budget: aiBudget, cache: aiCache, strategy: algorithm, op: op)
        modelFacts = f
        setAlgorithm(algorithm)
        return e
    }
    public func setAlgorithm(_ a: String) {
        algorithm = a
        if a == "rules" || modelFacts.isEmpty { facts = ruleFacts } else if a == "llm" { facts = modelFacts } else {
            facts = ruleFacts.reduce(into: [:]) { o, kv in let l = modelFacts[kv.key]; o[kv.key] = l.map { $0.engine != "rules" && $0.confidence >= max(0.5, kv.value.confidence - 0.1) } == true ? l! : kv.value }
        }
    }
    public func suggestNames(_ op: Operation = Operation("names")) throws -> Int {
        let t = try need(), m = try model(op)
        defer { m.finish() }
        op.begin("Asking for names", t.files.count)
        aiBudget.config = AIBudgetConfig.from(settings); aiBudget.beginRun()
        let (n, e) = try Assistant.nameStems(m, t.files, &facts, batch: settings["llm.batch"].int ?? 12, budget: aiBudget, cache: aiCache, op: op)
        notes = e
        return n
    }
    public var naming: NamingConvention { (try? NamingConvention(json: settings["naming"])) ?? NamingConvention() }
    public func naming(for s: Spec) -> NamingConvention {
        let own = naming
        if !(settings["naming_per_strategy"].flag ?? true) { return own }
        var c = (try? NamingConvention(preset: Naming.methodPreset[s.method] ?? "iso-kebab")) ?? NamingConvention()
        c.versionFormat = own.versionFormat; c.targetOS = own.targetOS; c.maxLength = own.maxLength; c.useModelStems = own.useModelStems
        return c
    }
    public func propose(_ id: String, label: String? = nil, naming conv: NamingConvention? = nil, op: Operation = Operation("propose")) throws -> Proposal {
        let t = try need(), known = Strategies.candidates.first { $0.id == id }?.label
        op.begin("Building the proposal", t.files.count)
        var p: Proposal
        if id.hasPrefix("@") {
            let a = String(id.dropFirst()), k = settings["cluster.k"].int ?? 0, assign: [String: [String]]
            switch a {
            case "tfidf", "agglomerative": assign = try Cluster.byContent(t.files, facts, k: k, agglomerate: a == "agglomerative", op: op)
            case "date": assign = Cluster.byDate(t.files, facts)
            case "embed":
                let want = settings["cluster.embed_model"].text, m = try ModelServer.connect(settings, model: want.isEmpty ? "nomic-embed-text" : want, op: op, log: log)
                defer { m.finish() }
                assign = try Cluster.byEmbedding(t.files, facts, k: k, server: m, model: m.model, op: op)
            default: throw NestoraError(.invalid, "Unknown strategy '\(id)'.")
            }
            let s = Spec("keep")
            p = try Proposal.build(t, &facts, s, label: label ?? Workspace.algorithms.first { $0.0 == a }?.1 ?? a, naming: conv ?? naming(for: s), assign: assign, algorithm: a, rules: rules)
        } else {
            let s = try Spec(parse: id)
            p = try Proposal.build(t, &facts, s, label: label ?? known, naming: conv ?? naming(for: s), algorithm: algorithm, rules: rules)
        }
        p.origin = id
        if let i = proposals.firstIndex(where: { $0.origin == id && $0.edits == 0 }) { proposals[i] = p } else { proposals.append(p) }
        selected = p.id
        return p
    }
    public func proposal(_ key: String? = nil) throws -> Proposal {
        guard let k = key ?? selected, let p = proposals.first(where: { $0.id == k || $0.origin == k || $0.label == k }) else { throw NestoraError(.missing, "No proposal yet. Choose a strategy first.") }
        return p
    }
    public func renameFoldersWithModel(_ id: String, _ op: Operation = Operation("folder names")) throws -> Int {
        guard let i = proposals.firstIndex(where: { $0.id == id }) else { throw NestoraError(.missing, "No such proposal.") }
        let m = try model(op)
        defer { m.finish() }
        var n = 0
        for (path, name) in try Assistant.folderNames(m, proposals[i], budget: aiBudget).sorted(by: { $0.key.filter { $0 == "/" }.count > $1.key.filter { $0 == "/" }.count }) where name != path.baseName { if (try? proposals[i].renameFolder(path, name)) != nil { n += 1 } }
        return n
    }
    /// A full reorganisation goes to a separate copy unless you choose to change the folder itself.
    public func apply(_ p: Proposal, copyTo dest: String?, op: Operation = Operation("apply")) throws -> String {
        let t = try need(), j = try dest.map { try Apply.copyTree(t, p, dest: $0, op: op) } ?? Apply.inPlace(t, p, conflictPolicy: conflictPolicy, op: op)
        log.add(.done, "Applied \(p.label)\(dest == nil ? "" : " to a copy").")
        if dest == nil { try scan() }
        return j
    }

    // MARK: plans
    @discardableResult public func tidy(_ cfg: TidyConfig? = nil, op: Operation = Operation("tidy")) throws -> ReviewPlan {
        let c = cfg ?? TidyConfig(settings: settings), p = try Tidy.scan(root, c, settings: settings, op: op, log: log)
        try p.save()
        if !c.part.isEmpty { Partition.scanned(root, c.part, p.items.count) }
        plan = p
        log.add(.info, "Tidy found \(p.items.count) proposals.")
        return p
    }
    @discardableResult public func rulesFirst(identical: String = "consolidate", op: Operation = Operation("rules")) throws -> RulesFirstResult {
        let pack = settings["rulesfirst.pack"].text, r = try RulesFirst.propose(root, pack: pack.isEmpty ? (FS.isFile(RulePack.userPath) ? RulePack.userPath : nil) : pack, rules: rules, identical: identical, dateNest: settings["rulesfirst.date_nest"].flag ?? false, config: ScanConfig(settings: settings), op: op)
        try r.plan.save(); plan = r.plan
        return r
    }
    @discardableResult public func deepScan(_ cfg: DeepConfig? = nil, op: Operation = Operation("deep scan")) throws -> ReviewPlan {
        let p = try DeepScan.run(root, cfg ?? DeepConfig(settings: settings), rules: rules, settings: settings, op: op, log: log)
        try p.save(); plan = p
        return p
    }
    @discardableResult public func loadPlan() -> ReviewPlan? { if FS.isFile(ReviewPlan.path(root)) { plan = try? ReviewPlan.load(ReviewPlan.path(root)) }; return plan }
    public func applyPlan(_ hash: String, copyTo: String? = nil, confirm: String? = nil, op: Operation = Operation("apply")) throws -> String {
        guard let p = plan ?? loadPlan() else { throw NestoraError(.missing, "No reviewed plan. Scan and review first.") }
        let j = try p.apply(hash, copyTo: copyTo, confirm: confirm, op: op)
        log.add(.done, "Applied the reviewed plan \(hash.cprefix(12)).")
        if tree != nil, copyTo == nil { try scan() }
        return j
    }
    public func undo(_ journal: String? = nil) throws -> String {
        let s = try Apply.undo(root, journal: journal)
        Partition.afterUndo(root)
        log.add(.done, s)
        if tree != nil { try scan() }
        return s
    }
    public func learn() throws -> Int {
        guard let p = plan else { throw NestoraError(.missing, "No review to learn from.") }
        let r = p.learnedRules(rules)
        rules = r; saveRules()
        return r.count
    }
    public func saveRules() { settings.set("rules", .array(rules.map(\.json))); settings.save() }
    public func tag(_ ids: [String], _ tag: String, remove: Bool = false) throws {
        let t = tag.trimmed
        if t.isEmpty { throw NestoraError(.invalid, "The tag is empty.") }
        for id in ids {
            facts[id]?.tags.removeAll { $0 == t }; ruleFacts[id]?.tags.removeAll { $0 == t }
            if !remove { facts[id]?.tags.append(t); ruleFacts[id]?.tags.append(t) }
        }
    }
    public func search(_ q: String) throws -> [FileNode] {
        let t = try need()
        var d = Set((plan?.report["identical"]["groups"].arr ?? []).flatMap { $0["members"].strings })
        if plan == nil, q.lowercased().contains("dup:") { // no tidy yet: compare the files now
            let same = Dictionary(grouping: t.files.filter { $0.size > 0 }, by: \.size).values.filter { $0.count > 1 }.flatMap { $0 }
            d = Set(Dictionary(grouping: same) { (try? Hash.file(root + "/" + $0.rel)) ?? $0.id }.values.filter { $0.count > 1 }.flatMap { $0.map(\.rel) })
        }
        return try Search.run(t, facts, q, dupes: d)
    }

    // MARK: sessions
    public func saveSession(_ path: String) throws {
        let j: JSON = ["nestora_session": 1, "root": .string(root), "algorithm": .string(algorithm), "selected": selected.map { .string($0) } ?? .null, "proposals": .array(proposals.map(\.json)),
                       "tags": .object(Dictionary((tree?.files ?? []).compactMap { f in facts[f.id].flatMap { $0.tags.isEmpty ? nil : (f.rel, JSON.strs($0.tags)) } }, uniquingKeysWith: { a, _ in a }))]
        try FS.writePrivate(path, j.pretty)
    }
    public static func openSession(_ path: String, settings: Settings = Settings()) throws -> Workspace {
        guard let j = JSON.load(path), j["nestora_session"].int == 1 else { throw NestoraError(.invalid, "This is not a Nestora session file.") }
        let w = try Workspace(j["root"].text, settings: settings)
        try w.scan()
        w.setAlgorithm(j["algorithm"].str ?? "hybrid")
        for f in w.tree!.files { let t = j["tags"][f.rel].strings; if !t.isEmpty { w.facts[f.id]?.tags = t; w.ruleFacts[f.id]?.tags = t } }
        let ids = Set(w.tree!.files.map(\.id))
        w.proposals = try j["proposals"].arr.map(Proposal.init(json:)).filter { Set($0.targets.keys) == ids }
        w.selected = j["selected"].str.flatMap { s in w.proposals.contains { $0.id == s } ? s : nil } ?? w.proposals.first?.id
        return w
    }
}
