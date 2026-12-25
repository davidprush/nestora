// The row above each tab: what is true now on the left, what you can do on the right.
import SwiftUI
import NestoraCore

struct Strip: View {
    @ObservedObject var m: AppModel
    var name: String { m.snap.proposal.map(nick) ?? "" }
    func short(_ s: String) -> String { let t = s.split(separator: "(").first.map(String.init)?.trimmed ?? s; return t.count > 24 ? t.prefix(23) + "…" : t }
    var body: some View {
        let s = m.snap, p = m.plan
        if let b = m.busy { let _ = m.tick; Pill(.accent, b.name.uppercased()); Note("\(b.phase) \(b.total > 0 ? "\(b.done) of \(b.total)" : "") \(b.item)"); Spacer(); Btn("Cancel", "esc") { b.cancel() } }
        else if m.ws == nil && ![.settings, .naming].contains(m.tab) { Pill(.plain, "NO FOLDER OPEN"); Note("Step 1 needs a folder"); Spacer(); Btn("Choose a folder…", "", .primary) { m.chooseFolder() } }
        else {
            switch m.tab {
            case .actions:
                let names = ["", "SCAN", "REVIEW", "FINALISE", "DRY RUN", "APPLY", "UNDO"]
                Pill(.accent, "NEXT: STEP \(m.next.rawValue) · \(names[m.next.rawValue])")
                if let t = s.tree { Pill(.good, "SCAN \(t.files.count)/\(t.files.count)") }
                Pill(.warn, "\(p?.count(.pending) ?? 0) PENDING"); Pill(m.problems > 0 ? .bad : .plain, "\(m.problems) PROBLEMS")
                Spacer(); Btn("Partition…") { m.makeParts() }.disabled(!m.ready); Btn("Tidy this folder…", "Z", .primary) { m.tidy() }
            case .space:
                Segments(["1 UP", "2 UP", "3 UP"], m.ups - 1) { m.ups = $0 + 1 }
                Pill(.plum, "CAMERAS LINKED"); Note("Drag to rotate · ⇧ drag to pan · scroll to zoom"); Spacer()
                Btn("Spin", "", m.spinning ? .focus : .plain) { m.spinning.toggle() }; Btn("Reset camera") { m.camera = Camera(); m.spinning = false }; Btn("Generate proposals", "P", .primary) { m.generate() }.disabled(!m.ready)
            case .graph:
                let all: [(String, String)] = [("current", "CURRENT")] + s.proposals.prefix(3).map { ($0.id, nick($0).uppercased()) }
                Segments(all.map(\.1), all.firstIndex { $0.0 == m.graphShows } ?? 0) { m.graphShows = all[$0].0; if $0 > 0 { m.choose(all[$0].0) } }
                Pill(.accent, "\(s.tree?.files.count ?? 0) FILES"); Pill(.cyan, "\(m.graphShows == "current" ? s.tree?.dirs.count ?? 0 : s.measures[m.graphShows]?.folders ?? 0) FOLDERS"); Spacer()
                Segments(["GRAPH + TREE", "GRAPH", "TREE"], m.graphMode) { m.graphMode = $0 }
                Btn("Fit") { m.graphZoom = 1 }; Btn("Export image…") { m.exportGraph() }
            case .details:
                let f = m.pickedFile
                Pill(.accent, f != nil ? "1 FILE SELECTED" : m.pick == .none ? "NOTHING SELECTED" : "FOLDER SELECTED")
                if let i = m.planIndex { Pill(p!.items[i].status == .accepted ? .good : .warn, "CHANGE \(p!.items[i].status.rawValue.uppercased())") }
                Spacer()
                Btn("Rename…") { m.renamePicked() }.disabled(m.pick == .none); Btn("Move to…") { m.movePicked() }.disabled(m.pick == .none); Btn("Change category…") { m.categoryPicked() }.disabled(f == nil); Btn("Tag…") { m.tagForm([f!.id]) }.disabled(f == nil)
                Btn("Review this change", "", .primary) { m.row = m.planIndex ?? 0; m.filterRow = 0; m.reviewing = true }.disabled(m.planIndex == nil)
            case .compare:
                Pill(.accent, "\(s.proposals.count) PROPOSALS"); Pill(.plain, "\(s.tree?.files.count ?? 0) FILES EACH"); Spacer()
                Btn("Hybrid builder…") { m.hybrid() }; Btn("See in 3D") { m.tab = .space }.disabled(s.proposals.isEmpty)
                if s.proposal == nil { Btn("Generate proposals", "P", .primary) { m.generate() } } else { Btn("Use \(name) and review", "", .primary) { m.reviewProposal() } }
            case .dryRun:
                if m.dry != nil { Pill(.good, "DRY RUN PASSED") } else { Pill(.warn, "NOT CHECKED YET") }
                Pill(.accent, "PLAN \(m.short(p?.hash ?? ""))"); Pill(.plain, "\(p?.count(.accepted) ?? 0) ACCEPTED · \(p?.count(.rejected) ?? 0) REJECTED"); Spacer()
                Btn("Copy hash") { m.copyText(p?.hash ?? "") }.disabled(p?.hash.isEmpty ?? true); Btn("Export report…") { m.save("dry-run.txt", (m.dry?.lines ?? []).joined(separator: "\n") + "\n") }.disabled(m.dry == nil)
                if p?.hash.isEmpty ?? true { Btn("Finalise", "H", .primary) { m.finalise() } } else { Btn(m.dry == nil ? "Dry run" : "Run again", "", m.dry == nil ? .primary : .plain) { m.dryRun() } }
            case .strategies:
                let model = s.strategies.contains { $0.modelScore != nil }
                Pill(.accent, "13 STRATEGIES"); Pill(m.ranked ? .good : .plain, !m.ranked ? "NOT RANKED YET" : model ? "RANKED BY RULES + MODEL" : "RANKED BY RULES"); if !model { Pill(.plain, "NO MODEL USED") }; Spacer()
                Btn("Rank with a local model") { m.rank(model: true) }.disabled(m.flag("llm.rules_only")); Btn("Hybrid builder…") { m.hybrid() }
                if !m.ranked { Btn("Rank strategies", "", .primary) { m.rank(model: false) } } else { let c = m.strategy; Btn("Add \(short(c?.label ?? "")) proposal", "", .primary) { if let c { m.propose(c.id, then: nil) } } }
            case .insights:
                Pill(.accent, "\(s.stats?.files ?? 0) FILES"); Pill(.cyan, "\(s.stats?.folders ?? 0) FOLDERS"); Pill(.plain, "\(sizeText(s.stats?.bytes ?? 0)) · DEPTH \(s.stats?.depth ?? 0)"); Spacer(); Note("Export report")
                Segments(["MARKDOWN", "CSV", "JSON"], m.reportKind) { m.reportKind = $0 }; Btn("Export…", "", .primary) { m.exportReport() }
            case .search:
                Field("words, ext:pdf, size>2MB, tag:todo …", text: $m.query, icon: true, focus: true, size: 13.6) { m.search() }
                Pill(m.searchError.isEmpty ? .good : .bad, m.searchError.isEmpty ? "\(m.hits.count) MATCHES" : "CHECK THE SEARCH"); Btn("Clear") { m.query = ""; m.search() }; Btn("Tag results…", "", .primary) { m.tagForm(m.hits.map(\.id)) }.disabled(m.hits.isEmpty)
            case .log:
                Segments(["ALL", "INFO", "WARNINGS \(m.log.filter { $0.level == .warn }.count)", "ERRORS \(m.log.filter { $0.level == .error }.count)"], m.logFilter) { m.logFilter = $0 }
                if s.interrupted > 0 { Pill(.bad, "INTERRUPTED APPLY") } else { Pill(.good, "NO INTERRUPTED APPLY") }; Spacer()
                Btn("Copy log") { m.copyText(m.log.map { "\(clock($0.time)) \($0.level.rawValue.uppercased()) \($0.text)" }.joined(separator: "\n")) }; Btn("Undo latest change", "U", .primary) { m.askUndo(nil) }.disabled(!s.history.contains { !$0.undone && $0.mode != "copy" })
            case .checks:
                let r = p?.report ?? [:]
                Pill(.plum, "\(r["identical"]["totals"]["extras"].int ?? 0) EXTRA COPIES"); Pill(.bad, "\(m.sensitive.reduce(0) { $0 + $1.1 }) SENSITIVE"); Pill(.warn, "\(m.clutter.reduce(0) { $0 + $1.1 }) CLUTTER ITEMS"); Spacer()
                Btn("Check again") { m.tidy() }; Btn("Review these changes", "", .primary) { m.filterRow = 0; m.review() }.disabled(p?.items.isEmpty ?? true)
            case .naming:
                Pill(.accent, m.draft.label.uppercased()); Btn2(on: m.flag("naming_per_strategy"), "Use each strategy’s own naming") { m.toggle("naming_per_strategy") }; Spacer()
                Btn("Reset") { m.resetNaming() }; Btn("Save naming", "", .primary) { m.saveNaming() }.disabled(m.draft == m.saved)
            case .deep:
                let ps = s.parts?.parts ?? []
                if ps.isEmpty { Pill(.plain, "NO PARTS YET") } else { let skip = ps.filter { $0.status == "skipped" }.count, wait = ps.filter { $0.status == "pending" }.count; Pill(.good, "\(ps.filter { $0.finished }.count - skip) PARTS FINISHED"); Pill(.accent, "\(ps.count - wait - ps.filter { $0.finished }.count) TO REVIEW"); Pill(.plain, "\(wait) PENDING · \(skip) SKIPPED") }
                Spacer(); Btn(ps.isEmpty ? "Build parts…" : "Rebuild parts…", "", ps.isEmpty ? .primary : .plain) { m.makeParts() }; Btn("Next part", "N", ps.isEmpty ? .plain : .primary) { m.nextPart() }.disabled(ps.isEmpty)
            case .settings:
                Pill(.good, "LOCAL ONLY · CLOUD REFUSED"); if m.flag("swap.enabled") { Pill(.good, "SWAP PROTECTION ON") } else { Pill(.warn, "SWAP PROTECTION OFF") }; Spacer()
                Btn("Show settings file") { m.showSettings() }; Btn("Reset…") { m.askReset() }
            }
        }
    }
}
func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d) }
struct Btn2: View { // a tick box with its label, on its own
    let on: Bool, text: String, action: () -> Void
    init(on: Bool, _ t: String, action: @escaping () -> Void) { self.on = on; text = t; self.action = action }
    var body: some View { Button(action: action) { HStack(spacing: 8) { Mark(on: on, round: false); Text(text).font(.ui(13.4)).lineLimit(1) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(text).accessibilityValue(on ? "on" : "off") }
}
