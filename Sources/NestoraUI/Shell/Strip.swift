// The sub-pill and action strip directly under the unified top bar.
import SwiftUI
import NestoraCore

struct Strip: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let s = m.snap, pl = m.plan
        // Sub-pills (Option+1..3)
        HStack(spacing: 4) {
            ForEach(Array(m.tab.subTabs.enumerated()), id: \.offset) { idx, title in
                let active = m.currentSubTab == idx
                Button { m.selectSubTab(idx) } label: {
                    HStack(spacing: 4) {
                        Text(title).font(.ui(12.2, active ? .semibold : .medium))
                        Text("⌥\(idx + 1)").font(.mono(9.8)).foregroundStyle(active ? (p.mac ? Color.white.opacity(0.8) : p.ac.opacity(0.8)) : p.mu)
                    }
                    .foregroundStyle(active ? (p.mac ? .white : p.ac) : p.t2)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? (p.mac ? p.ac : p.ac.opacity(0.16)) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(active ? p.ac.opacity(0.4) : p.bd.opacity(0.6), lineWidth: 0.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subtab-\(m.tab.rawValue)-\(idx)")
            }
        }

        if m.ws == nil && !(m.tab == .ai || (m.tab == .rules && m.currentSubTab == 2) || (m.tab == .system && m.currentSubTab == 2)) {
            Spacer(); Pill(.plain, "NO FOLDER OPEN"); Btn("Open folder…", "", .primary) { m.chooseFolder() }.disabled(!m.idle)
        } else {
            Spacer(minLength: 6)
            switch (m.tab, m.currentSubTab) {
            // 1. Organize
            case (.organize, 0):
                if let pl {
                    Pill(pl.count(.pending) > 0 ? .warn : .good, "\(pl.count(.accepted)) ACCEPTED · \(pl.count(.pending)) PENDING")
                }
                Btn("Review Sheet", "V", pl != nil && pl!.count(.pending) > 0 ? .primary : .plain) { m.reviewing = true }.disabled(pl == nil)
                Btn("Dry run", "", m.dry == nil && pl?.hash.isEmpty == false ? .primary : .plain) { m.dryRun() }.disabled(pl == nil || !m.idle)
                Btn("Apply", "", m.dry != nil ? .primary : .plain) { m.selectTab(.organize, sub: 2) }.disabled(m.dry == nil || !m.idle)
            case (.organize, 1):
                Pill(.accent, "\(s.proposals.count) PROPOSALS")
                Btn("Generate 4", "G", s.proposals.isEmpty ? .primary : .plain) { m.generate() }.disabled(!m.ready)
                Btn("Review chosen", "", .primary) { m.reviewProposal() }.disabled(s.proposal == nil || !m.idle)
            case (.organize, _):
                Pill(m.dry != nil ? .good : .warn, m.dry != nil ? "DRY RUN PASSED" : "DRY RUN NEEDED")
                Btn("Run dry run") { m.dryRun() }.disabled(pl == nil || !m.idle)

            // 2. Explore
            case (.explore, 0):
                Segments(["2D Graph", "3D Space"], m.explore3D ? 1 : 0) { m.explore3D = $0 == 1 }
                if !m.explore3D {
                    Segments(["Current", "Proposal"], m.graphShows == "proposal" ? 1 : 0) { m.graphShows = $0 == 1 ? "proposal" : "current" }
                } else {
                    Btn(m.spinning ? "Pause" : "Spin") { m.spinning.toggle() }
                }
            case (.explore, 1):
                Pill(.accent, "\(s.tree?.files.count ?? 0) FILES")
                Btn("Review Sheet", "V") { m.reviewing = true }.disabled(pl == nil)
            case (.explore, _):
                Pill(.accent, "\(m.hits.count) MATCHES")
                Btn("Clear") { m.query = ""; m.hits = []; m.searchError = "" }.disabled(m.query.isEmpty)

            // 3. Dedupe & Clean
            case (.dedupe, 0):
                let idTotals = pl?.report["identical"]["totals"]
                let groups = idTotals?["groups"].int ?? 0
                let hits = idTotals?["cache_hits"].int ?? 0
                let misses = idTotals?["cache_misses"].int ?? 0
                Pill(groups > 0 ? .warn : .good, "\(groups) DUP GROUPS")
                if hits + misses > 0 {
                    Pill(.cyan, "CACHE \(hits * 100 / max(1, hits + misses))% HIT")
                }
                Btn("Scan Duplicates", "", .primary) { m.tidy() }.disabled(!m.ready)
                Btn("Review Sheet", "V") { m.reviewing = true }.disabled(pl == nil)
            case (.dedupe, 1):
                if let st = s.stats { Pill(.accent, "\(st.files) FILES · \(sizeText(st.bytes))") }
                Btn("Export report…") { m.exportReport() }.disabled(s.proposal == nil && pl == nil)
            case (.dedupe, _):
                let ps = s.parts?.parts ?? []
                Pill(ps.isEmpty ? .plain : .good, ps.isEmpty ? "NO PARTS YET" : "\(ps.count) PARTS")
                Btn(ps.isEmpty ? "Build parts…" : "Rebuild parts…", "", ps.isEmpty ? .primary : .plain) { m.makeParts() }.disabled(!m.ready)
                Btn("Next part", "N") { m.nextPart() }.disabled(ps.isEmpty || !m.idle)

            // 4. Rules & Watch
            case (.rules, 0):
                Pill(.accent, "\(s.strategies.count) STRATEGIES")
                Btn("Rank strategies") { m.rank(model: false) }.disabled(!m.ready)
                Btn("Generate 4", "G", .primary) { m.generate() }.disabled(!m.ready)
            case (.rules, 1):
                Pill(m.isWatching ? .good : .plain, m.isWatching ? "FSEVENTS ACTIVE · 0% IDLE CPU" : "WATCHER PAUSED")
                Btn(m.isWatching ? "Stop Watch" : "Start FSEvents Watch", "", .primary) { m.setWatch(!m.isWatching) }.disabled(m.ws == nil)
            case (.rules, _):
                Pill(.accent, m.draft.label.uppercased())
                Btn("Reset") { m.resetNaming() }
                Btn("Save naming", "", .primary) { m.saveNaming() }.disabled(m.draft == m.saved)

            // 5. AI & Budgets
            case (.ai, _):
                let snap = m.aiBudgetSnapshot
                Pill(.good, "LOCAL-ONLY · CLOUD REFUSED")
                Pill(.cyan, "\(Int((snap.hitRate * 100).rounded()))% CACHE HIT")
                Btn("Apply Confidence Gate") { m.applyConfidenceGateToPlan() }.disabled(pl == nil)
                Btn("Clear Cache") { m.clearAICache() }.disabled(m.aiCacheCount == 0)

            // 6. System
            case (.system, 0):
                Pill(.accent, "\(s.history.count) JOURNAL ENTRIES")
                Btn("Undo last apply", "", .warn) { m.undo() }.disabled(!m.idle || s.history.first { !$0.undone } == nil)
            case (.system, 1):
                Pill(.good, "SAFETY CHECKS")
                Btn("Run checks") { m.tidy() }.disabled(!m.ready)
            case (.system, _):
                Pill(.good, "LOCAL ONLY · CLOUD REFUSED")
                Pill(m.flag("swap.enabled") ? .good : .warn, m.flag("swap.enabled") ? "SWAP GUARD ON" : "SWAP GUARD OFF")
                Btn("Show settings file") { m.showSettings() }
                Btn("Reset…") { m.askReset() }
            }
        }
    }
}
func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d) }
struct Btn2: View { // a tick box with its label, on its own
    let on: Bool, text: String, action: () -> Void
    init(on: Bool, _ t: String, action: @escaping () -> Void) { self.on = on; text = t; self.action = action }
    var body: some View { Button(action: action) { HStack(spacing: 8) { Mark(on: on, round: false); Text(text).font(.ui(13)).lineLimit(1) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(text).accessibilityValue(on ? "on" : "off") }
}
