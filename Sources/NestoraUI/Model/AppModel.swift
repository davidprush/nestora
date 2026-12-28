// Everything the window shows, and the only place that starts work. Long work runs off the main thread;
// the views read a finished snapshot, so a scan can never show half a result.
import SwiftUI
import NestoraCore

public enum Tab: String, CaseIterable, Hashable {
    case organize = "ORGANIZE"
    case explore = "EXPLORE"
    case dedupe = "DEDUPE"
    case rules = "RULES"
    case ai = "AI"
    case system = "SYSTEM"
}
public extension Tab {
    var title: String {
        switch self {
        case .organize: "Organize"
        case .explore: "Explore"
        case .dedupe: "Dedupe & Clean"
        case .rules: "Rules & Watch"
        case .ai: "AI & Budgets"
        case .system: "System"
        }
    }
    var shortTitle: String {
        switch self {
        case .organize: "Organize"
        case .explore: "Explore"
        case .dedupe: "Dedupe"
        case .rules: "Rules"
        case .ai: "AI"
        case .system: "System"
        }
    }
    var subTabs: [String] {
        switch self {
        case .organize: ["Actions", "Compare", "Dry Run"]
        case .explore: ["Graph & 3D", "Details", "Search"]
        case .dedupe: ["Duplicates", "Insights", "Deep Scan"]
        case .rules: ["Rules", "Watch & Sched", "Naming"]
        case .ai: ["Routing", "Budgets & Cache", "Privacy"]
        case .system: ["Activity & Undo", "Checks", "Settings"]
        }
    }
    var showsSidebarByDefault: Bool {
        switch self {
        case .organize, .explore, .dedupe: true
        case .rules, .ai, .system: false
        }
    }
}

/// Isolated progress publisher so long tasks update only the status bar (<= 4 Hz, event-driven), never triggering full-UI 8.3 Hz tick storms.
@MainActor public final class ProgressHUD: ObservableObject {
    @Published public var snapshot: ProgressSnapshot?
    public init() {}
}
enum Pick: Equatable { case none, file(String), folder(String) }

struct Snapshot {
    var tree: Tree?, facts: [String: Facts] = [:], strategies: [Strategy] = [], proposals: [Proposal] = [], chosen: String?, algorithm = "hybrid"
    var stats: FolderStats?, current: FolderNode?, nodes: [String: FolderNode] = [:], measures: [String: Proposal.Stats] = [:], similar: [[String]] = []
    var history: [HistoryEntry] = [], parts: Partition?, interrupted = 0, ignore: [String] = []
    var proposal: Proposal? { proposals.first { $0.id == chosen } }
}
struct FormField { var label: String, value = "", options: [(String, String)] = [], tall = false, hint = "" }
struct Form { var title: String, note = "", text = "", fields: [FormField] = [], ok = "Save", danger = false, action: ([String]) throws -> Void }

@MainActor public final class AppModel: ObservableObject {
    @Published public var tab = Tab.organize
    @Published public var subTab: [Tab: Int] = [:]
    @Published public var sidebarOverride: Bool? = nil
    @Published public var explore3D = false
    @Published var palette: Palette
    /// The saved theme choice: system, dark, light, huddy or huddy-slate.
    @Published var themeChoice: String
    private var appearanceWatch: NSObjectProtocol?
    @Published var snap = Snapshot()
    @Published var plan: ReviewPlan?
    @Published var dry: ReviewPlan.DryRun?
    @Published var dryHash = ""
    @Published var ranked = false
    @Published var reviewing = false
    @Published var form: Form?
    @Published var message: (title: String, text: String)?
    @Published var pick = Pick.none
    @Published var showProposal = false
    @Published var filter = ""
    @Published var open: Set<String> = [""]
    @Published var busy: Operation?
    public let progress = ProgressHUD()
    @Published var log: [LogEntry] = []
    @Published var query = ""
    @Published var hits: [FileNode] = []
    @Published var searchError = ""
    @Published var servers: [ModelServer.Found] = []
    @Published var checked = false
    @Published var suggestions: [(rel: String, to: String, when: Date)] = []
    @Published var copyMode = false
    @Published var row = 0
    @Published var filterRow = 0
    @Published var ups = 3
    @Published var camera = Camera()
    @Published var spinning = false
    @Published var graphMode = 0
    @Published var graphZoom = 1.0
    @Published var graphShows = "current"
    @Published var logFilter = 0
    @Published var part: String?
    @Published var identical = "consolidate"          // Trash is a choice for one run only
    @Published var manual: Manifest?
    @Published var strategyID = ""
    @Published var reportKind = 0
    @Published var draft: NamingConvention
    @Published var strayMeaning = false
    public let settings: Settings
    let activity = ActivityLog()
    var ws: Workspace?
    /// Tests and pictures use made-up values here, so nothing about the Mac they ran on is shown.
    var stand: (memory: String, swap: Double)?
    var now: Date { fixedNow ?? Date() }
    var fixedNow: Date?
    private let queue = DispatchQueue(label: "nestora.work", qos: .userInitiated)
    private var watcher: Watcher?

    public init(settings: Settings = Settings()) {
        self.settings = settings
        let choice = Palette.choice(settings["theme"].text)
        themeChoice = choice
        palette = Palette.resolve(choice, systemDark: Palette.systemIsDark)
        draft = (try? NamingConvention(json: settings["naming"])) ?? NamingConvention()
        activity.onChange = { [weak self] in DispatchQueue.main.async { self.map { $0.log = $0.activity.entries } } }
        if !settings.error.isEmpty { message = ("Settings", settings.error) }
        appearanceWatch = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, self.themeChoice == "system" else { return }; self.palette = Palette.resolve("system", systemDark: Palette.systemIsDark) }
        }
    }

    // MARK: running work
    var idle: Bool { busy == nil }
    public var working: Bool { !idle }
    var ready: Bool { idle && snap.tree != nil }
    public var currentSubTab: Int { subTab[tab] ?? 0 }
    public func selectTab(_ t: Tab, sub: Int? = nil) {
        tab = t
        if let sub { subTab[t] = max(0, min(t.subTabs.count - 1, sub)) }
        if t == .system, currentSubTab == 2, !checked, stand == nil { checkServers() }
    }
    public func selectSubTab(_ i: Int) {
        let clamped = max(0, min(tab.subTabs.count - 1, i))
        subTab[tab] = clamped
        if tab == .system, clamped == 2, !checked, stand == nil { checkServers() }
    }
    public var showSidebar: Bool { sidebarOverride ?? tab.showsSidebarByDefault }
    public func toggleSidebar() { sidebarOverride = !showSidebar }
    public var conflictPolicy: ConflictPolicy {
        ConflictPolicy.parse(settings["conflict_policy"].text)
    }
    public func setConflictPolicy(_ policy: ConflictPolicy) {
        settings.set("conflict_policy", .string(policy.rawValue))
        objectWillChange.send()
    }
    public var aiBudgetConfig: AIBudgetConfig { AIBudgetConfig.from(settings) }
    public var aiBudgetSnapshot: AIBudgetSnapshot { ws?.aiBudget.snapshot ?? AIBudgetManager(config: aiBudgetConfig).snapshot }
    public var aiCacheCount: Int { ws?.aiCache?.count ?? 0 }
    public func clearAICache() {
        ws?.aiCache?.clear()
        activity.add(.info, "Cleared AI content-hash cache.")
        objectWillChange.send()
    }
    public func setAIConfig(_ key: String, _ value: JSON) {
        settings.set("ai." + key, value)
        ws?.aiBudget.config = AIBudgetConfig.from(settings)
        objectWillChange.send()
    }
    public func applyConfidenceGateToPlan() {
        guard let p = plan else { return }
        let gate = ConfidenceGate(config: aiBudgetConfig)
        let res = gate.apply(to: p)
        try? p.save()
        activity.add(.info, "Confidence gate: \(res.autoAccepted) auto-accepted, \(res.routedToReview) routed to Review, \(res.held) held.")
        objectWillChange.send()
    }
    public var isWatching: Bool { watcher?.isWatching ?? false }
    public var watchBackend: String { watcher?.backend ?? "FSEvents" }
    func run(_ name: String, _ work: @escaping (Workspace, Operation) throws -> Void, then: (() -> Void)? = nil) {
        guard idle, let ws else { return }
        let op = Operation(name), log = activity
        busy = op
        let hud = progress
        hud.snapshot = op.snapshot
        op.onProgress = { snap in DispatchQueue.main.async { hud.snapshot = snap } }
        nonisolated(unsafe) let w = ws, job = work
        queue.async {
            var failure: Error?
            do { try job(w, op) } catch { failure = error }
            nonisolated(unsafe) let s = AppModel.snapshot(w), plan = w.plan
            DispatchQueue.main.async {
                op.onProgress = nil; hud.snapshot = nil; self.busy = nil
                self.snap = s; self.plan = plan; self.forgetStale()
                if let f = failure {
                    let stopped = (f as? NestoraError)?.kind == .cancelled
                    log.add(stopped ? .warn : .error, stopped ? "\(name) was cancelled." : "\(name): \(describe(f))")
                    if !stopped { self.message = (name, describe(f)) }
                } else { then?() }
            }
        }
    }
    nonisolated static func snapshot(_ w: Workspace) -> Snapshot {
        var s = Snapshot()
        s.tree = w.tree; s.facts = w.facts; s.strategies = w.strategies; s.proposals = w.proposals; s.chosen = w.selected; s.algorithm = w.algorithm
        if let t = w.tree {
            s.stats = FolderStats(t, w.facts); s.current = FolderNode.current(t); s.similar = Similar.groups(t, limit: 60)
            for p in w.proposals { s.nodes[p.id] = FolderNode.proposed(p, title: nick(p)); s.measures[p.id] = p.stats(t) }
        }
        s.history = Apply.history(w.root); s.parts = Partition.load(w.root); s.interrupted = Apply.incomplete(w.root).count; s.ignore = Scanner.readIgnore(w.root)
        return s
    }
    func refresh() { if let ws, idle { snap = AppModel.snapshot(ws); plan = ws.plan; forgetStale() } }
    private func forgetStale() {
        if dryHash != plan?.hash || dryHash.isEmpty { dry = nil; dryHash = "" }
        if case .file(let id) = pick, snap.tree?.byID[id] == nil { pick = .none }
        row = min(row, max(0, (plan?.items.count ?? 1) - 1))
    }
    /// Small changes that need no progress bar. Any refusal is shown as it is worded.
    @discardableResult func attempt(_ title: String, _ f: () throws -> Void) -> Bool {
        do { try f(); return true } catch { message = (title, describe(error)); return false }
    }

    // MARK: folders
    public func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = false; p.prompt = "Open"; p.message = "Choose one folder. Nestora reads it and suggests changes."
        if p.runModal() == .OK, let u = p.url { openFolder(u.path) }
    }
    public func openFolder(_ path: String) {
        guard idle else { return }
        attempt("Open folder") {
            watcher?.stop(); watcher = nil; suggestions = []
            let w = try Workspace(path, settings: settings, log: activity)
            ws = w; pick = .none; query = ""; hits = []; ranked = false; showProposal = false; open = [""]; dry = nil; dryHash = ""; part = nil; manual = nil; filter = ""; graphShows = "current"
            activity.add(.info, "Folder opened: \(w.root.baseName)")
            snap = Snapshot(); plan = nil
            if !Apply.incomplete(w.root).isEmpty { offerRecovery() } else { firstScan() }
        }
    }
    private func firstScan() {
        let cfg = tidyConfig()
        run("Scan", { w, op in
            try w.scan(op)
            // A review that was left half done is picked up again; otherwise a fresh tidy plan is made.
            if let p = w.loadPlan(), p.items.contains(where: { $0.status != .pending }), FS.isDir(w.root) { w.log.add(.info, "Continuing the saved review.") } else { try w.tidy(cfg, op: op) }
        }) { [self] in selectTab(.organize, sub: 0); open.formUnion((snap.current?.folders ?? []).prefix(4).map(\.path)); settings.addRecent(ws!.root, note: "\(snap.tree!.files.count) files · \(plan?.count(.pending) ?? 0) pending"); if settings["watch"].flag ?? false { setWatch(true) } }
    }
    public func trySample() {
        attempt("Sample folder") {
            let base = AppPaths.cache + "/samples"
            try FS.mkdirs(base)
            var n = 1
            while FS.lexists("\(base)/Sample Archive\(n > 1 ? " \(n)" : "")") { n += 1 }
            openFolder(try DemoTree.makeSample("\(base)/Sample Archive\(n > 1 ? " \(n)" : "")"))
        }
    }
    func offerRecovery() {
        form = Form(title: "Interrupted apply", text: "An earlier apply in this folder did not finish. Nestora can put every moved file back where it was. Nothing is deleted.", ok: "Restore the folder") { [self] _ in recover() }
    }
    func recover() { run("Recover", { w, op in for s in try Apply.recover(w.root) { w.log.add(.done, s) }; try w.scan(op) }) { [self] in selectTab(.system, sub: 0) } }
    func rescan() { snap.tree == nil && ws != nil ? firstScan() : tidy() }

    // MARK: the six steps
    func tidyConfig() -> TidyConfig { var c = TidyConfig(settings: settings); c.identical = identical; return c }
    func tidy(_ change: ((inout TidyConfig) -> Void)? = nil) {
        var c = tidyConfig()
        change?(&c)
        run("Scan and tidy", { w, op in try w.scan(op); try w.tidy(c, op: op) }) { [self] in if !(tab == .system && currentSubTab == 1) && !(tab == .dedupe && currentSubTab == 2) { selectTab(.organize, sub: 0) }; row = 0 }
    }
    enum Step: Int { case scan = 1, review, finalise, dry, apply, undo }
    var next: Step {
        guard let p = plan, snap.tree != nil else { return .scan }
        if p.items.isEmpty { return snap.history.contains { !$0.undone && $0.mode != "copy" } ? .undo : .scan }
        if p.count(.pending) > 0 && p.count(.accepted) == 0 || p.count(.accepted) == 0 { return .review }
        if p.hash.isEmpty { return p.count(.pending) > 0 ? .review : .finalise }
        return dry == nil ? .dry : .apply
    }
    var problems: Int { plan.map { p in p.items.filter { !p.problems($0).isEmpty }.count } ?? 0 }
    func finalise() {
        guard idle, let p = plan else { return }
        if attempt("Finalise", { _ = try p.finalize(); try p.save() }) { activity.add(.info, "Plan finalised, \(p.count(.accepted)) changes, \(p.hash.cprefix(12))."); dry = nil; dryHash = ""; reviewing = false; touch() }
    }
    func dryRun() {
        guard let p = plan, !p.hash.isEmpty else { message = ("Dry run", "Finalise the plan first (step 3)."); return }
        var out: ReviewPlan.DryRun?
        nonisolated(unsafe) let plan = p
        run("Dry run", { _, _ in out = try plan.dryRun(plan.hash) }) { [self] in dry = out; dryHash = p.hash; copyMode = (!p.isTidy || !p.method.isEmpty) && p.method != "rules-first" && settings["apply_mode"].text != "in-place"; selectTab(.organize, sub: 2); activity.add(.done, "Dry run passed for plan \(short(p.hash)).") }
    }
    func apply() {
        guard let p = plan, dry != nil, dryHash == p.hash else { message = ("Apply", "Run the dry run for this exact plan first (step 4)."); return }
        var dest: String?
        if copyMode {
            let s = NSSavePanel()
            s.nameFieldStringValue = (ws?.root.baseName ?? "Folder") + " organised"; s.prompt = "Build here"; s.message = "Choose a name for the separate copy. The original folder is not changed."
            guard s.runModal() == .OK, let u = s.url else { return }
            dest = u.path
        }
        let h = p.hash, to = dest
        run("Apply", { w, op in _ = try w.applyPlan(h, copyTo: to, op: op); if to == nil { w.plan = nil; try w.tidy(TidyConfig(settings: w.settings), op: op) } }) { [self] in dry = nil; dryHash = ""; identical = "consolidate"; selectTab(.organize, sub: 0); message = ("Applied", to == nil ? "Every change was made and written to the journal. Undo puts everything back." : "The copy is ready. The original folder is unchanged.") }
    }
    func undo(_ id: String? = nil) {
        run("Undo", { w, op in _ = try w.undo(id); w.plan = nil; try w.tidy(TidyConfig(settings: w.settings), op: op) }) { [self] in selectTab(.system, sub: 0) }
    }
    func askUndo(_ h: HistoryEntry?) {
        guard let e = h ?? snap.history.first(where: { !$0.undone && $0.mode != "copy" }) else { message = ("Undo", "There is no applied plan to undo."); return }
        form = Form(title: "Undo \(e.label)", text: "\(e.count) changes from \(e.time) are put back. Files changed since then are left as they are and reported.", ok: "Undo these changes") { [self] _ in undo(e.id) }
    }
    func touch() { objectWillChange.send() }

    // MARK: review
    var visible: [Int] {
        guard let p = plan else { return [] }
        return p.items.indices.filter { i in
            let x = p.items[i]
            switch filterRow { case 1: return x.status == .pending; case 2: return x.change == "rename" || x.change == "folder"; case 3: return x.change == "identical"; case 4: return !x.sensitive.isEmpty; case 5: return !p.problems(x).isEmpty; default: return true }
        }
    }
    var item: PlanItem? { plan.flatMap { $0.items.indices.contains(row) ? $0.items[row] : nil } }
    func decide(_ s: PlanItem.Status) {
        guard idle, let p = plan, let i = item else { return }
        attempt("Review") { try p.set(i.id, s); try p.save() }
        let v = visible
        if s != .pending { row = v.first { $0 > row && p.items[$0].status == .pending } ?? v.first { p.items[$0].status == .pending } ?? row }
        dry = nil; dryHash = ""; touch()
    }
    func step(_ d: Int) { let v = visible; if v.isEmpty { return }; let k = v.firstIndex(of: row) ?? (d > 0 ? -1 : v.count); row = v[max(0, min(v.count - 1, k + d))] }
    func acceptAll() { guard idle, let p = plan else { return }; let v = Set(visible.map { p.items[$0].id }); attempt("Accept all") { p.acceptAll { v.contains($0.id) }; try p.save() }; dry = nil; dryHash = ""; touch() }
    func resetAll() { guard idle, let p = plan else { return }; p.resetAll(); attempt("Undo all") { try p.save() }; dry = nil; dryHash = ""; touch() }
    func editItem() {
        guard let p = plan, let i = item else { return }
        form = Form(title: "Edit change", note: i.src, fields: [FormField(label: "NAME", value: i.name)] + (p.isTidy ? [] : [FormField(label: "PARA FOLDER", value: i.para, options: p.targets.buckets.map { ($0, $0) }), FormField(label: "SUBFOLDER", value: i.subfolder)])) { [self] v in
            try p.edit(i.id, para: v.count > 1 ? v[1] : nil, subfolder: v.count > 2 ? v[2] : nil, name: v[0]); try p.save(); touch()
        }
    }
    func moveDate() { guard let p = plan, let i = item else { return }; attempt("Move the date") { try p.moveDateToEnd(i.id); try p.save() }; touch() }
    func nextKeeper(_ id: String? = nil) {
        guard let p = plan, let k = id ?? item?.id else { return }
        attempt("Choose keeper") { activity.add(.info, try p.nextKeeper(k)); try p.save() }
        touch()
    }
    func review() { guard plan != nil else { return }; if let p = plan, let f = p.items.firstIndex(where: { $0.status == .pending }) { row = f }; reviewing = true }

    // MARK: strategies and proposals
    func propose(_ id: String, _ label: String? = nil, then: Tab? = .organize) { run("Proposal", { w, op in _ = try w.propose(id, label: label, op: op) }) { [self] in chosen(); if let t = then { selectTab(t, sub: t == .organize ? 1 : nil) } } }
    func generate() { run("Proposals", { w, op in for id in ["keep", "para", "@tfidf", "chrono"] { try w.propose(id, op: op) }; w.selected = w.proposals.first { $0.origin.hasPrefix("para") }?.id ?? w.selected }) { [self] in chosen() } }
    private func chosen() { showProposal = true; graphShows = snap.chosen ?? "current"; open = [""]; if let n = snap.chosen.flatMap({ snap.nodes[$0] }) { open.formUnion(n.folders.prefix(5).map(\.path)) } }
    func choose(_ id: String) { guard idle, let ws else { return }; ws.selected = id; snap.chosen = id; chosen() }
    func removeProposal(_ id: String) { guard idle, let ws else { return }; ws.proposals.removeAll { $0.id == id }; if ws.selected == id { ws.selected = ws.proposals.first?.id }; refresh() }
    func reviewProposal() {
        guard let p = snap.proposal else { message = ("Review", "Choose a proposal first."); return }
        run("Prepare review", { w, _ in let plan = try ReviewPlan.from(w.tree!, p, method: p.origin.isEmpty ? p.spec.key : p.origin, label: p.label); try plan.save(); w.plan = plan }) { [self] in row = 0; filterRow = 0; selectTab(.organize, sub: 0); reviewing = true }
    }
    func rank(model: Bool) { run("Rank strategies", { w, op in if model { try w.rankWithModel(op) } else { w.strategies = try Strategies.rank(w.tree!, w.facts, op: op).list } }) { [self] in ranked = true; if model, let n = ws?.notes, !n.isEmpty { message = ("Rank with a local model", n.joined(separator: "\n")) } } }
    func setAlgorithm(_ a: String) {
        settings.set("algorithm", .string(a))
        if ["tfidf", "agglomerative", "embed", "date"].contains(a) { propose("@" + a, then: nil); return }
        run("Algorithm", { w, op in if a != "rules", w.modelFacts.isEmpty, !(w.settings["llm.rules_only"].flag ?? true) { for e in try w.analyseWithModel(op) { w.log.add(.warn, e) } }; w.setAlgorithm(a) })
    }
    func hybrid() {
        let m = Methods.all.map { ($0.id, $0.name) }
        form = Form(title: "Hybrid builder", text: "The first method makes the top folders. The second one works inside each of them.", fields: [FormField(label: "TOP FOLDERS", value: "para", options: m), FormField(label: "INSIDE THEM", value: "type", options: m), FormField(label: "NAME", value: "", hint: "optional")], ok: "Build proposal") { [self] v in propose(v[0] == v[1] ? v[0] : "\(v[0])>\(v[1])", v[2].isEmpty ? nil : v[2]) }
    }
    func editProposal(_ title: String, _ f: @escaping (inout Proposal) throws -> Void) {
        guard idle, let ws, let i = ws.proposals.firstIndex(where: { $0.id == ws.selected }) else { message = (title, "Choose a proposal first. The change is made there, not on the disk."); return }
        attempt(title) { try f(&ws.proposals[i]) }
        refresh()
    }

    // MARK: search, tags, watch
    func search() {
        guard let ws, idle, snap.tree != nil else { return }
        searchError = ""
        if query.trimmed.isEmpty { hits = []; return }
        do { hits = try ws.search(query) } catch { hits = []; searchError = describe(error) }
    }
    func tagForm(_ ids: [String]) {
        form = Form(title: "Tag \(ids.count) file\(ids.count == 1 ? "" : "s")", text: "Tags belong to Nestora. They do not change the file.", fields: [FormField(label: "TAG"), FormField(label: "DO", value: "add", options: [("add", "Add the tag"), ("remove", "Remove the tag")])]) { [self] v in try ws?.tag(ids, v[0], remove: v[1] == "remove"); refresh(); search() }
    }
    var tags: [(String, Int)] { var c = Counter(); for f in snap.facts.values { f.tags.forEach { c.add($0) } }; return c.mostCommon.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 } }
    func setWatch(_ on: Bool) {
        settings.set("watch", .bool(on)); watcher?.stop(); watcher = nil
        guard on, let ws else { touch(); return }
        let w = Watcher(ws.root, every: settings["watch_debounce_s"].num ?? 15)
        w.start { c in Task { @MainActor [weak self] in self?.suggest(c.added) } }
        watcher = w; touch()
    }
    private func suggest(_ added: [String]) {
        guard idle, let ws, !added.isEmpty else { return }
        for r in added.prefix(20) {
            let f = FactRules.guess(rel: r)
            let words = [f.topic, f.project].map { $0.lowercased() }.filter { !$0.isEmpty }, home = snap.tree?.dirs.first { d in words.contains(d.baseName.lowercased()) }
            suggestions.insert((r, home ?? joinPath(f.para, f.topic), Date()), at: 0)
        }
        suggestions = Array(suggestions.prefix(20)); activity.add(.info, "\(added.count) new file(s) noticed. Nothing was moved."); _ = ws
    }

    // MARK: parts, deep scan, hand-off
    func makeParts() {
        form = Form(title: "Split the folder into parts", text: "Each part is scanned, reviewed, applied and undone on its own. Identical files come first and folder names last.", fields: [FormField(label: "SPLIT BY", value: snap.parts?.by ?? "both", options: [("both", "Subfolder, big ones split"), ("subfolder", "Subfolder"), ("count", "Number of files")]), FormField(label: "MOST FILES", value: String(snap.parts?.maxFiles ?? settings["partition.max_files"].int ?? 50))], ok: "Build parts") { [self] v in
            guard let n = Int(v[1]) else { throw NestoraError(.invalid, "The number of files must be a whole number.") }
            guard let ws else { return }
            try Partition.rebuild(ws.root, by: v[0], maxFiles: n).save(); refresh(); selectTab(.dedupe, sub: 2)
        }
    }
    func nextPart(_ id: String? = nil) {
        guard let ps = snap.parts else { makeParts(); return }
        guard let p = id.flatMap({ i in ps.parts.first { $0.id == i } }) ?? ps.next else { message = ("Parts", "Every part is finished."); return }
        let base = tidyConfig()
        run("Part \(p.id)", { w, op in try w.tidy(try ps.config(p.id, base), op: op) }) { [self] in part = p.id; row = 0; filterRow = 0; if plan?.items.isEmpty == false { reviewing = true } else { message = ("Part \(p.id)", "Nothing to change here. Press Next part to go on.") } }
    }
    func markPart(_ s: String) { guard let id = part ?? snap.parts?.next?.id, var p = snap.parts else { return }; attempt("Parts") { try p.mark(id, s); try p.save() }; refresh() }
    func deepScan() { let c = DeepConfig(settings: settings); run("Deep scan", { w, op in try w.deepScan(c, op: op) }) { [self] in row = 0; filterRow = 0; reviewing = true } }
    func rulesFirst() { let i = identical; run("Rules first", { w, op in try w.rulesFirst(identical: i, op: op) }) { [self] in row = 0; filterRow = 0; reviewing = true } }
    func handoff() {
        guard let p = plan, !p.hash.isEmpty else { message = ("Hand-off", "Finalise a plan first."); return }
        attempt("Hand-off") { manual = try Handoff.manifest(p, p.hash, settings) }
        guard let m = manual else { return }
        form = Form(title: "Approve export", note: "\(m.entries.count) ITEMS", text: "Nestora makes checked copies for you to place by hand. Your vault is never written. Type the first 12 characters of the list hash to approve:\n\(m.hash.cprefix(12))", fields: [FormField(label: "HASH")], ok: "Export copies") { [self] v in
            let r = try Handoff.export(p, p.hash, approve: v[0], settings); message = ("Exported", "\(r.count) checked copies are in:\n\(r.folder)"); NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.folder)])
        }
    }
    func handoffFolders() { form = settingsForm("Hand-off folders", "Used only to write the placement list. Nestora never writes to a vault.", [("NOTES VAULT", "handoff.vault"), ("FILES FOLDER", "handoff.files_dir"), ("EXPORT FOLDER", "handoff.staging"), ("SB-PARA TOOL", "sbpara.path")]) }

    // MARK: settings
    func settingsForm(_ title: String, _ text: String, _ keys: [(String, String)], number: Bool = false) -> Form {
        Form(title: title, text: text, fields: keys.map { FormField(label: $0.0, value: number ? general(settings[$0.1].num ?? 0) : settings[$0.1].text) }) { [self] v in
            for (i, k) in keys.enumerated() { if number { guard let n = Double(v[i]), n >= 0 else { throw NestoraError(.invalid, "\(k.0) needs a number.") }; settings.set(k.1, .double(n)) } else { settings.set(k.1, .string(v[i].trimmed)) } }
            touch(); if checked { checkServers() }
        }
    }
    func flag(_ k: String) -> Bool { settings[k].flag ?? false }
    func toggle(_ k: String) { settings.set(k, .bool(!flag(k))); touch() }
    func setTheme(_ p: Palette) { chooseTheme(p.id) }
    /// Saves the choice made in Settings, Appearance. A choice made after the update is kept.
    func chooseTheme(_ id: String) {
        themeChoice = Palette.choice(id)
        palette = Palette.resolve(themeChoice, systemDark: Palette.systemIsDark)
        settings.set("theme", .string(themeChoice))
    }
    func checkServers() {
        nonisolated(unsafe) let s = settings
        DispatchQueue.global().async { let f = ModelServer.discover(s); DispatchQueue.main.async { self.servers = f; self.checked = true } }
    }
    func pickModels() {
        let all = servers.flatMap(\.models)
        if all.isEmpty { message = ("Local models", ModelServer.guidance); return }
        let o = [("", "none")] + all.map { ($0, $0) }
        form = Form(title: "Models for the deep scan", text: "Optional. The rules work without a model.", fields: [FormField(label: "CHAT", value: settings["deep.chat_model"].text, options: o), FormField(label: "PICTURES", value: settings["deep.vision_model"].text, options: o), FormField(label: "EMBEDDING", value: settings["deep.embed_model"].text, options: o)]) { [self] v in settings.set("deep.chat_model", .string(v[0])); settings.set("deep.vision_model", .string(v[1])); settings.set("deep.embed_model", .string(v[2])); touch() }
    }
    func editIgnore() {
        guard let ws else { return }
        let path = ws.root + "/" + Scanner.ignoreFile
        form = Form(title: "Ignore patterns", note: Scanner.ignoreFile.uppercased(), text: "One pattern per line. This file is saved in the folder and is also read by Dirlume.", fields: [FormField(label: "PATTERNS", value: FS.text(path) ?? "", tall: true)]) { [self] v in try FS.writePrivate(path, v[0].hasSuffix("\n") ? v[0] : v[0] + "\n", mode: 0o644); refresh() }
    }
    var modelName: String { flag("llm.rules_only") || settings["llm.model"].text.isEmpty ? "Rules only" : settings["llm.model"].text }
    func short(_ h: String) -> String { h.isEmpty ? "–" : "\(h.prefix(4))…\(h.suffix(4))".uppercased() }
    func save(_ name: String, _ text: String) { save(name, Data(text.utf8)) }
    func save(_ name: String, _ data: Data) {
        let s = NSSavePanel()
        s.nameFieldStringValue = name
        if s.runModal() == .OK, let u = s.url { attempt("Save") { try data.write(to: u, options: .atomic) } }
    }
    func copyText(_ t: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
    func saveSession() { guard let ws, snap.tree != nil else { return }; let s = NSSavePanel(); s.nameFieldStringValue = ws.root.baseName + ".nestora.json"; if s.runModal() == .OK, let u = s.url { attempt("Save session") { try ws.saveSession(u.path); settings.set("sessions", .array([["path": .string(u.path), "when": .string(stamp("yyyy-MM-dd"))]] + settings["sessions"].arr.filter { $0["path"].str != u.path }.prefix(7))) } } }
    func openSession(_ path: String? = nil) {
        var file = path
        if file == nil { let p = NSOpenPanel(); p.allowedContentTypes = [.json]; if p.runModal() == .OK { file = p.url?.path } }
        guard let f = file else { return }
        attempt("Load session") { let w = try Workspace.openSession(f, settings: settings); ws = w; _ = w.loadPlan(); refresh(); selectTab(.organize, sub: 1) }
    }

    // MARK: keys
    /// Single letters work whenever no text field is being edited.
    public func key(_ c: String, shift: Bool) -> Bool {
        if form != nil { return false }
        if message != nil { if c == "\u{1b}" || c == "\r" { message = nil; return true }; return false }
        if reviewing {
            switch c.lowercased() {
            case "a": shift ? acceptAll() : decide(.accepted); case "x": decide(.rejected); case "u": decide(.pending); case "e": editItem(); case "k": nextKeeper(); case "d": moveDate(); case "h": finalise()
            case "\u{1b}": reviewing = false; case "\u{F700}": step(-1); case "\u{F701}": step(1); default: return false
            }
            return true
        }
        switch c.lowercased() {
        case "v": review(); case "h": finalise(); case "z": tidy(); case "n": nextPart(); case "p": if ready { generate() }; case "u": askUndo(nil); case "\u{1b}": if let b = busy { b.cancel() } else { return false }
        default: return false
        }
        return true
    }
}
