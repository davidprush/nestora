import SwiftUI
import NestoraCore

struct ActionsTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    enum Look { case done, next, open, wait }
    var body: some View {
        Flex.across(spacing: 12) {
            Panel("ACTIONS", "ONE STEP AT A TIME · NOTHING MOVES UNTIL STEP 5", inset: false) { VStack(spacing: 0) { steps } }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("TIDY OPTIONS", "NEXT SCAN") { options }.flex(1.05)
                Panel("ACTIVITY", m.busy.map { $0.name.uppercased() } ?? (m.snap.tree == nil ? "WAITING" : "SCAN DONE")) { activity }.flex(1)
            }.fixed(322)
        }
    }
    @ViewBuilder var steps: some View {
        let n = m.next, q = m.plan, t = m.snap.tree, acc = q?.count(.accepted) ?? 0, pend = q?.count(.pending) ?? 0, hashed = !(q?.hash.isEmpty ?? true), can = m.idle
        let applied = m.snap.history.first { !$0.undone && $0.mode != "copy" }
        row(1, "Scan and tidy", "Read the folder and propose fixes. Your folders stay as they are.", t == nil ? "Next · read the folder first" : "Scanned \(t!.files.count) files · \(q?.items.count ?? 0) changes proposed", t == nil ? .next : .done) { Btn("Scan again", "⌘R", t == nil ? .primary : .plain) { m.rescan() }.disabled(!can) }
        row(2, "Review", "Accept, edit or reject each change, one row at a time or all together.", q == nil ? "Waiting: scan the folder first (step 1)" : q!.items.isEmpty ? "Nothing to review: this folder is tidy" : "\(n == .review ? "Next · " : "")\(pend) pending · \(acc) accepted · \(q!.count(.rejected)) rejected · \(m.problems) problems", n == .review ? .next : q == nil ? .wait : pend == 0 ? .done : .open) { Btn("Review changes", "V", n == .review ? .primary : .plain) { m.review() }.disabled(!can || (q?.items.isEmpty ?? true)) }
        row(3, "Finalise and hash", "Freeze the accepted changes and give the exact plan a SHA-256.", hashed ? "Plan \(m.short(q!.hash)) · \(acc) changes" : acc == 0 ? "Waiting: accept at least one change (step 2)" : m.problems > 0 ? "Waiting: fix or reject the \(m.problems) problems (step 2)" : "\(n == .finalise ? "Next" : "Ready when you are") · uses the \(acc) accepted changes only", hashed ? .done : acc == 0 ? .wait : n == .finalise ? .next : .open) { Btn("Finalise", "H", n == .finalise ? .primary : .plain) { m.finalise() }.disabled(!can || acc == 0) }
        row(4, "Dry run", "Re-check every file against the plan. Changes nothing.", m.dry != nil ? "Passed for this exact plan" : hashed ? "Next · checks \(acc) changes" : "Waiting: finalise the plan first (step 3)", m.dry != nil ? .done : hashed ? .next : .wait) { Btn("Dry run", "", n == .dry ? .primary : .plain) { m.dryRun() }.disabled(!can || !hashed) }
        row(5, "Apply", "Move and rename, with a journal written before each move.", m.dry != nil ? "Next · you confirm on the Dry run tab" : "Waiting: run the dry run for this hash first (step 4)", m.dry != nil ? .next : .wait) { Btn("Apply…", "", n == .apply ? .primary : .plain) { m.selectTab(.organize, sub: 2) }.disabled(!can || m.dry == nil) }
        row(6, "Undo and history", "Put back any applied plan, newest first.", applied.map { "Last applied: \($0.label) · \($0.count) changes" } ?? "Waiting: nothing applied yet", applied == nil ? .wait : .open, last: true) { Btn("Undo", "U") { m.askUndo(nil) }.disabled(!can || applied == nil) }
    }
    func row<B: View>(_ n: Int, _ t: String, _ d: String, _ s: String, _ k: Look, last: Bool = false, @ViewBuilder _ b: () -> B) -> some View {
        let c = switch k { case .done: p.gn; case .next: p.ac; case .open: p.am; case .wait: p.mu }
        return HStack(spacing: 15) {
            Text(k == .done ? "✓" : "\(n)").font(.mono(17, .bold)).foregroundStyle(c).frame(width: 38, height: 38).overlay(Circle().strokeBorder(c, lineWidth: 1.6))
            VStack(alignment: .leading, spacing: 2) { Text("\(n). \(t)").font(.ui(15.5, .bold)); Text(d).font(.ui(13.2)).foregroundStyle(p.t2); Text(s).font(.mono(12)).foregroundStyle(c) }.lineLimit(1)
            Spacer(minLength: 8); b()
        }.padding(.horizontal, 14).frame(maxHeight: .infinity).background(alignment: .leading) { if k == .next { p.sel.overlay(alignment: .leading) { p.ac.frame(width: 3) } } }
            .overlay(alignment: .bottom) { if !last { p.bd.opacity(0.55).frame(height: 1) } }.opacity(k == .wait ? 0.78 : 1)
    }
    @ViewBuilder var options: some View {
        VStack(spacing: 0) {
            opt("Rename bad file names", "rename_files"); opt("Rename bad folder names", "rename_folders"); opt("Move a leading date to the end", "move_dates"); opt("Identical files → _Duplicates", "duplicates")
            opt("Sensitive files → _Sensitive_Data", "sensitive"); opt("Titles from a local model", "titles"); opt("Suggest stray files", "stray", last: true)
        }.disabled(!m.idle)
    }
    func opt(_ t: String, _ k: String, last: Bool = false) -> some View { Choice(t, m.flag("tidy." + k)) { if k == "titles", !m.flag("tidy.titles"), m.flag("llm.rules_only") { m.message = ("Titles from a local model", "Choose a local model in Settings first. Everything else works without one.") } else { m.toggle("tidy." + k) } } }
    @ViewBuilder var activity: some View {
        let b = m.busy, total = b?.total ?? m.snap.tree?.files.count ?? 0, done = b?.done ?? total, part = total == 0 ? 0 : Double(done) / Double(total)
        VStack(spacing: 7) {
            Bar(part, b == nil ? p.gn : p.ac)
            HStack { Note("\(done) of \(total)"); Spacer(); Note("\(Int(part * 100))%" + (b == nil ? m.plan?.stats["seconds"].num.map { String(format: " · %.1f s", $0) } ?? "" : "")) }
            VStack(spacing: 0) {
                let last = Array(m.log.suffix(4))
                ForEach(last) { e in Line { HStack(spacing: 10) { Dot(e.level == .error ? .bad : e.level == .warn ? .warn : .accent); Text(e.text).help(e.text) } } end: { Note(clock(e.time)) } }
                Line(last: true) { Text("\(m.log.filter { $0.level == .warn }.count) warnings · \(m.log.filter { $0.level == .error }.count) errors").foregroundStyle(p.t2) } end: { EmptyView() }
            }
        }
    }
}
struct FirstOpen: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let recent = m.settings["recent_folders"].arr, sessions = m.settings["sessions"].arr
        Flex.across(spacing: 12) {
            VStack(spacing: 13) {
                Image(systemName: "arrow.down").font(.system(size: 34, weight: .semibold)).foregroundStyle(p.cy).padding(.top, 12).background { Image(systemName: "folder").font(.system(size: 88, weight: .thin)).foregroundStyle(p.ac) }.frame(height: 96)
                Text("Drop a folder here").font(.ui(25, .bold)); Text("Nestora reads it and suggests changes. Nothing moves until you approve it.").font(.ui(15)).foregroundStyle(p.t2)
                HStack(spacing: 8) { Btn("Choose a folder…", "", .primary) { m.chooseFolder() }; Btn("Try the sample folder") { m.trySample() } }.padding(.top, 4)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 12).fill(p.sf)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(p.bs, style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
                .padding(16).background(p.mac ? p.card.opacity(p.id == "light" ? 0.6 : 0.5) : p.card).overlay { if p.mac { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(p.bd.opacity(0.7), lineWidth: 0.5) } else { Rectangle().strokeBorder(p.bd) } }.clipShape(RoundedRectangle(cornerRadius: p.mac ? 10 : 0, style: .continuous)).overlay { if !p.mac { Corners().fill(p.ac) } }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("RECENT FOLDERS") { if recent.isEmpty { Empty("Folders you open are listed here.") } else { Lines(recent.count, minRow: 44, maxRow: 74) { i in Button { m.openFolder(recent[i]["path"].text) } label: { two(recent[i]["path"].text.baseName, recent[i]["note"].text, String(recent[i]["when"].text.prefix(10)), i == recent.count - 1) }.buttonStyle(.plain) } } }.flex(1.1)
                Panel("SAVED SESSIONS", extra: { Btn("Load…") { m.openSession() } }) { if sessions.isEmpty { Empty("Save a set of proposals from the File menu.") } else { Lines(sessions.count) { i in Button { m.openSession(sessions[i]["path"].text) } label: { Line(sessions[i]["path"].text.baseName.replacingOccurrences(of: ".nestora.json", with: ""), sessions[i]["when"].text) }.buttonStyle(.plain) } } }.flex(0.65)
                Panel("BEFORE YOU START") { VStack(spacing: 0) { DotLine(.good, "Works with no model installed"); DotLine(.good, "Reads only the folder you choose"); DotLine(.good, "Every apply can be undone"); DotLine(.accent, "macOS may ask for folder access") } }.flex(1)
            }.fixed(372)
        }
    }
    func two(_ a: String, _ b: String, _ c: String, _ last: Bool) -> some View { Line(last: last) { VStack(alignment: .leading, spacing: 1) { Text(a).font(.ui(14, .bold)); Note(b) } } end: { Note(c) } }
}
