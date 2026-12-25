// The Review sheet and the small forms that open over the window.
import SwiftUI
import NestoraCore

struct Sheet<C: View>: View {
    @Environment(\.pal) private var p
    @ViewBuilder var content: C
    var body: some View { ZStack { Color(red: 0.008, green: 0.02, blue: 0.04).opacity(0.8).contentShape(Rectangle()).onTapGesture {}; content } }
}
struct ReviewSheet: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    func kind(_ i: PlanItem) -> String { switch i.change { case "identical": "Identical"; case "sensitive": "Sensitive"; case "folder": i.isDir ? "Folder" : "Move"; case "stray": "Stray"; case "rename": i.source == "date" || i.whyName.lowercased().contains("date") ? "Date to end" : "Rename"; default: i.isDir ? "Folder" : "Move" } }
    var body: some View {
        let q = m.plan!, v = m.visible, it = m.item, n = q.items
        Sheet {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Rectangle().fill(p.cy).frame(width: 7, height: 7); Text("REVIEW").font(.mono(13, .semibold))
                    Note(q.isTidy ? "\(q.method.isEmpty ? "TIDY PLAN · FOLDERS KEPT" : "PROPOSAL") · \(n.count) CHANGES" : "\(q.method == "rules-first" ? "RULES FIRST" : "PARA DEEP SCAN") · \(n.count) CHANGES"); Spacer()
                    Pill(.warn, "\(q.count(.pending)) PENDING"); Pill(.good, "\(q.count(.accepted)) ACCEPTED"); Pill(.bad, "\(q.count(.rejected)) REJECTED"); Pill(m.problems > 0 ? .bad : .plain, "\(m.problems) PROBLEMS")
                }.padding(.horizontal, 12).frame(height: 43)
                p.bd.frame(height: 1)
                VStack(spacing: 11) {
                    HStack {
                        Segments(["ALL \(n.count)", "PENDING \(q.count(.pending))", "NAMES \(n.filter { $0.change == "rename" || $0.change == "folder" }.count)", "IDENTICAL \(n.filter { $0.change == "identical" }.count)", "SENSITIVE \(n.filter { !$0.sensitive.isEmpty }.count)", "PROBLEMS \(m.problems)"], m.filterRow) { m.filterRow = $0; if let f = m.visible.first { m.row = f } }
                        Spacer(); Note("Showing \(v.count) of \(n.count) · the list scrolls inside this card")
                    }
                    if v.isEmpty { Empty("Nothing in this list.") } else {
                        Table([Col("CHANGE", 112), Col("BEFORE", 440), Col("AFTER"), Col("DECISION", 112)], count: v.count, chosen: v.firstIndex(of: m.row), pick: { m.row = v[$0] }) { k in
                            let i = n[v[k]]
                            return [Cell(kind(i)), Cell(i.src), Cell(i.deletes ? (i.action == "trash" ? "Trash" : "Permanent delete") : i.target, q.problems(i).isEmpty ? .text : .bad), Cell(i.status.rawValue, i.status == .accepted ? .good : i.status == .rejected ? .bad : .warn)]
                        }
                    }
                    Box {
                        HStack(alignment: .center, spacing: 18) {
                            VStack(alignment: .leading, spacing: 4) {
                                if let i = it {
                                    let bad = q.problems(i)
                                    Text("SELECTED · \(kind(i).uppercased())").font(.mono(11.5, .semibold)).foregroundStyle(p.mu)
                                    Text("before  \(i.src)").font(.mono(12.6)); Text("after   \(i.deletes ? "Trash" : i.target)").font(.mono(12.6))
                                    Text(bad.isEmpty ? why(i) : bad.joined(separator: " ")).font(.ui(14)).foregroundStyle(bad.isEmpty ? p.t2 : p.rd).lineLimit(2)
                                }
                            }.lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) { Btn("Edit…", "E") { m.editItem() }.disabled(it == nil || it?.change == "identical"); Btn("Choose keeper…", "K") { m.nextKeeper() }.disabled(it?.change != "identical") }
                                Btn("Move date to end", "D") { m.moveDate() }.disabled(it == nil || it?.change == "identical")
                            }.frame(width: 300, alignment: .leading)
                        }
                    }.frame(height: 108)
                    HStack(spacing: 8) {
                        Btn("Accept all", "⇧A", .good) { m.acceptAll() }; Btn("Accept", "A", .good) { m.decide(.accepted) }; Btn("Reject", "X", .bad) { m.decide(.rejected) }; Btn("Undo decision", "U") { m.decide(.pending) }; Btn("Undo all") { m.resetAll() }
                        Spacer(); Btn("Close", "esc") { m.reviewing = false }; Btn("Finalise + hash", "H", .primary) { m.finalise() }.disabled(q.count(.accepted) == 0)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 11)
            }.background(p.mac ? p.win.opacity(0.92) : p.card).overlay(RoundedRectangle(cornerRadius: p.mac ? 10 : 4, style: .continuous).strokeBorder(p.ac)).clipShape(RoundedRectangle(cornerRadius: p.mac ? 10 : 4, style: .continuous)).overlay { if !p.mac { Corners().fill(p.ac).allowsHitTesting(false) } }.padding(.horizontal, 86).padding(.top, 74).padding(.bottom, 46)
        }
    }
    func why(_ i: PlanItem) -> String {
        if i.change == "identical" { return "Same SHA-256 as \(i.keeper), which stays." + (i.whyName.isEmpty ? "" : " \(i.whyName)") }
        var out: [String] = []
        for t in [i.whyName, i.whySubfolder, i.whyPara].filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) where !out.contains(where: { $0.contains(t) }) { out.append(t) }
        return out.joined(separator: " · ")
    }
}
struct FormSheet: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    let form: Form
    @State private var values: [String]
    @State private var error = ""
    init(m: AppModel, form: Form) { self.m = m; self.form = form; _values = State(initialValue: form.fields.map(\.value)) }
    var body: some View {
        Sheet {
            Panel(form.title.uppercased(), form.note) {
                VStack(alignment: .leading, spacing: 12) {
                    if !form.text.isEmpty { Para(form.text).textSelection(.enabled) }
                    ForEach(form.fields.indices, id: \.self) { i in
                        let f = form.fields[i]
                        HStack(alignment: f.tall ? .top : .center, spacing: 10) {
                            Note(f.label).frame(width: 110, alignment: .leading)
                            if !f.options.isEmpty { Picker("", selection: $values[i]) { ForEach(f.options.contains { $0.0 == values[i] } ? f.options : [(values[i], values[i])] + f.options, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden().accessibilityLabel(f.label) }
                            else if f.tall { TextEditor(text: $values[i]).font(.mono(12.6)).scrollContentBackground(.hidden).padding(6).background(p.sf).overlay(Rectangle().strokeBorder(p.bs)).frame(height: 330) }
                            else { Field(f.hint.isEmpty ? f.label.lowercased() : f.hint, text: $values[i]) { go() } }
                        }
                    }
                    if !error.isEmpty { Text(error).font(.ui(13)).foregroundStyle(p.rd).fixedSize(horizontal: false, vertical: true) }
                    HStack { Spacer(); Btn("Cancel", "esc", .focus) { m.form = nil }.keyboardShortcut(.cancelAction); Btn(form.ok, "", form.danger ? .warn : .primary) { go() } }
                }.padding(.vertical, 5)
            }.frame(width: form.fields.contains(where: \.tall) ? 760 : 560).fixedSize(horizontal: false, vertical: true)
        }
    }
    func go() { do { m.form = nil; try form.action(values) } catch { m.form = form; self.error = describe(error) } }
}
struct MessageSheet: View {
    @ObservedObject var m: AppModel
    let title: String, text: String
    var body: some View { Sheet { Panel(title.uppercased()) { VStack(alignment: .leading, spacing: 12) { Para(text).textSelection(.enabled); HStack { Spacer(); Btn("OK", "", .focus) { m.message = nil } } }.padding(.vertical, 5) }.frame(width: 600).fixedSize(horizontal: false, vertical: true) } }
}
