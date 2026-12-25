// Naming, Deep scan and Settings.
import SwiftUI
import NestoraCore

struct NamingTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    static let more: [(String, String)] = [("train", "Train-Case"), ("pascal", "PascalCase"), ("lower", "lower case")]
    var body: some View {
        let d = m.draft, rules = m.ws?.rules ?? []
        GeometryReader { g in let small = g.size.width < 1100
        Flex.across(spacing: 12) {
            Panel("PRESETS", "\(Naming.presets.count)") { VStack(spacing: 0) { ForEach(Naming.presets) { x in
                Button { if let c = try? NamingConvention(preset: x.id) { m.draft = c } } label: { Line(last: x.id == Naming.presets.last?.id, lit: d.preset == x.id) { HStack(spacing: 10) { Mark(on: d.preset == x.id, round: true); VStack(alignment: .leading, spacing: 0) { Text(x.name).font(.ui(13.2, .bold)); Text(x.example).font(.mono(11.4)).foregroundStyle(p.t2) } } } end: { EmptyView() } }.buttonStyle(.plain)
            } } }.fixed(small ? 262 : 304)
            Flex(axis: .vertical, spacing: 12) {
                Panel("FORMAT") { VStack(alignment: .leading, spacing: 0) {
                    line("TEMPLATE") { Button { m.editTemplate() } label: { Text(d.template).font(.mono(12.6)).padding(.horizontal, 10).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 5).fill(p.sf)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.bs)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Template") }
                    line("VERSION") { Segments(Naming.versionFormats, Naming.versionFormats.firstIndex(of: d.versionFormat) ?? -1) { m.draft.versionFormat = Naming.versionFormats[$0] } }
                    line("CASE") { let c = ["kebab", "snake", "camel", "title", "keep"]; HStack(spacing: 8) { Segments(c, c.firstIndex(of: d.textCase) ?? -1) { m.draft.textCase = c[$0] }; more(Self.more.first { $0.0 == d.textCase }?.0, Self.more.map(\.0)) { m.draft.textCase = $0 } } }
                    line("DATE") { let f = ["YYYY-MM-DD", "YYYYMMDD"], o = Naming.dateFormats.filter { !f.contains($0) }; HStack(spacing: 8) { Segments(f.map { Naming.formatDate("2025-03-14", $0) }, f.firstIndex(of: d.dateFormat) ?? -1) { m.draft.dateFormat = f[$0] }; more(o.contains(d.dateFormat) ? d.dateFormat : nil, o) { m.draft.dateFormat = $0 } } }
                    line("VALID ON") { Segments(["all systems", "macOS", "Windows", "Linux"], Naming.systems.firstIndex(of: d.targetOS) ?? 0) { m.draft.targetOS = Naming.systems[$0] } }
                } }.fixed(236)
                Panel("LIVE PREVIEW", m.snap.tree == nil ? "EXAMPLES" : "YOUR FILES") { VStack(alignment: .leading, spacing: 8) {
                    let list = preview
                    Table([Col("NOW"), Col("WITH THIS NAMING")], count: list.count) { i in [Cell(list[i].0), Cell(list[i].1, Naming.issues(list[i].1, d.targetOS).isEmpty ? .good : .warn)] }
                    Note(d.preset == "keep" ? "Keep names leaves dates where they are. Tidy moves a leading date to the end." : "A date is never at the start of a name.")
                } }.flex(1)
            }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("RULES", "FIRST MATCH WINS") { VStack(alignment: .leading, spacing: 8) {
                    if rules.isEmpty { Empty("Your own if-then rules appear here.\nThey only propose.") } else { Lines(rules.count, minRow: 62, maxRow: 92) { i in
                        let r = rules[i]
                        Line(last: i == rules.count - 1) { HStack(spacing: 10) { Button { m.toggleRule(i) } label: { Mark(on: r.enabled, round: false) }.buttonStyle(.plain).accessibilityLabel("Use \(r.name)"); VStack(alignment: .leading, spacing: 0) { Text(r.name).font(.ui(14, .bold)); Note(r.conditions.map { "\($0.field) \($0.op.replacingOccurrences(of: "_", with: " ")) \($0.value.str ?? ($0.value.arr.isEmpty ? $0.value.canonical : $0.value.strings.joined(separator: ", ")))" }.joined(separator: r.any ? " or " : ", ")); Note(r.actions.map { "\($0.type) \($0.to)\($0.template)\($0.value)" }.joined(separator: ", "), .accent) } } } end: { EmptyView() }
                            .contextMenu { Button("Edit…") { m.addRule(i) }; Button("Remove") { m.removeRule(i) } }.onTapGesture(count: 2) { m.addRule(i) }
                    } }
                    ViewThatFits(in: .horizontal) { ruleButtons("Add rule…"); ruleButtons("Add…") }.disabled(m.ws == nil)
                } }.flex(1.4)
                Panel("NAMES FROM CONTENTS", "OPTIONAL") { VStack(alignment: .leading, spacing: 8) { Para("A local model can suggest a title for names such as scan0001. Each one is marked and still needs review."); Btn("Suggest titles…") { m.suggestTitles() }.disabled(!m.ready || m.flag("llm.rules_only")) } }.fixed(166)
            }.fixed(small ? 250 : 300)
        }
        }
    }
    var preview: [(String, String)] {
        guard let t = m.snap.tree else { return Naming.examples.prefix(8).map { ($0.orig, Naming.render(m.draft, $0)) } }
        let odd = t.files.sorted { Naming.issues($0.name).count > Naming.issues($1.name).count }.prefix(5), step = max(1, t.files.count / 5)
        var seen = Set<String>()
        return (Array(odd) + stride(from: 0, to: t.files.count, by: step).map { t.files[$0] }).filter { seen.insert($0.id).inserted }.prefix(9).enumerated().map { i, f in
            let x = m.snap.facts[f.id]; var c = NameContext(f.name, ext: f.ext, stem: x?.stem ?? "", date: m.draft.dateSource == "modified" ? String(f.mtime.prefix(10)) : x?.date ?? "", project: x?.project ?? "", topic: x?.topic ?? ""); c.seq = i; c.kind = x?.kind ?? ""; c.para = x?.para ?? ""; return (f.name, Naming.render(m.draft, c))
        }
    }
    func ruleButtons(_ add: String) -> some View { HStack(spacing: 8) { Btn(add) { m.addRule() }; Btn("Load…") { m.loadRules() }; Btn("Examples") { m.exampleRules() } }.fixedSize() }
    func line<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View { HStack(spacing: 8) { Note(t).frame(width: 74, alignment: .leading); v(); Spacer(minLength: 0) }.frame(maxHeight: .infinity) }
    func more(_ on: String?, _ all: [String], _ f: @escaping (String) -> Void) -> some View {
        Menu { ForEach(all, id: \.self) { x in Button(x) { f(x) } } } label: { Text(on ?? "\(all.count) more…").font(.mono(12, .semibold)).foregroundStyle(on == nil ? p.t2 : p.ac).padding(.horizontal, 9).padding(.vertical, 5).background(on == nil ? .clear : p.sel).overlay(Rectangle().strokeBorder(on == nil ? p.bs : p.ac)) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
struct DeepTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let ps = m.snap.parts, l = ps?.parts ?? [], s = m.settings, wait = l.filter { $0.finished }.count
        func model(_ k: String) -> String { s[k].text.isEmpty ? "none" : s[k].text }
        return Flex.across(spacing: 12) {
            Panel("PARTS", "LARGE FOLDER, SMALL REVIEWS") { VStack(spacing: 8) {
                HStack(spacing: 10) { Bar(l.isEmpty ? 0 : Double(wait) / Double(l.count), p.gn); Note(l.isEmpty ? "not split" : "\(wait) of \(l.count) finished or skipped") }
                if l.isEmpty { VStack(spacing: 12) { Spacer(); Text("Split a big folder into parts and review them one at a time.").font(.ui(14)).foregroundStyle(p.t2); Btn("Build parts…", "", .primary) { m.makeParts() }.disabled(!m.ready); Spacer() } } else {
                    Table([Col("PART", 62), Col("STATUS", 108), Col("ITEMS", 72, right: true), Col("CHANGES", 88, right: true), Col("SCOPE")], count: l.count, chosen: l.firstIndex { $0.id == (m.part ?? ps?.next?.id) }, pick: { m.part = l[$0].id }) { i in
                        let x = l[i], t: Tone = ["applied", "done"].contains(x.status) ? .good : x.status == "skipped" ? .warn : x.status == "pending" ? .muted : .accent
                        return [Cell(x.id), Cell(x.status == "scanned" ? "to review" : x.status, t), Cell("\(x.count)"), Cell(x.status == "pending" || x.status == "skipped" ? "–" : "\(x.proposals)"), Cell(x.label, plain: true)]
                    }
                }
                HStack(spacing: 8) { Note("SPLIT BY"); Segments(["BOTH", "SUBFOLDER", "COUNT"], ["both", "subfolder", "count"].firstIndex(of: ps?.by ?? s["partition.mode"].text) ?? 0) { m.rebuildParts(["both", "subfolder", "count"][$0]) }.disabled(!m.ready); Note("MAX FILES"); Button { m.makeParts() } label: { Text("\(ps?.maxFiles ?? s["partition.max_files"].int ?? 50)").font(.mono(12.6)).padding(.horizontal, 10).padding(.vertical, 4).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.bs)) }.buttonStyle(.plain); Spacer(); Btn("Open part") { m.nextPart(m.part) }.disabled(l.isEmpty || !m.idle); Btn("Skip") { m.markPart("skipped") }.disabled(l.isEmpty || !m.idle); Btn("Reset") { m.markPart("pending") }.disabled(l.isEmpty || !m.idle) }
            } }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("PARA DEEP SCAN", "OPT-IN") { VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) { Line("Chat model", model("deep.chat_model")); Line("Picture model", model("deep.vision_model")); Line("Embedding model", model("deep.embed_model")); Line("Confidence needed", String(format: "%.2f", s["deep.threshold"].num ?? 0.7)); Line("PARA folders", s["deep.vault"].text.isEmpty ? "built-in set" : "from your vault"); Line("Unsure files go to", "Inbox", last: true) }
                    Para("Suggests a new PARA home for every file. Works by rules when no model is chosen. Stops safely if swap grows too much, then continues later.")
                    HStack(spacing: 8) { Btn("Pick models…") { m.pickModels() }; Btn("Rules first…") { m.rulePack() }; Btn("Start deep scan…", "", .primary) { m.askDeep() }.disabled(!m.ready) }
                } }.flex(1.4)
                Panel("HAND-OFF", "OPTIONAL · FOR A NOTES VAULT") { VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) { Line("Hand-off list", m.plan?.hash.isEmpty ?? true ? "needs a finalised plan" : m.manual.map { "\($0.entries.count) items" } ?? "ready"); Line("Notes tool link", SbPara.find(m.settings) == nil ? "sb-para not found · optional" : "read only"); Button { m.learn() } label: { Line("Learned rules", "\(m.ws?.rules.filter { $0.name.lowercased().hasPrefix("learned") }.count ?? 0) · click to learn from edits", last: true) }.buttonStyle(.plain) }
                    HStack(spacing: 8) { Btn("Approve export…") { m.handoff() }.disabled(m.plan?.hash.isEmpty ?? true); Btn("Folders…") { m.handoffFolders() }; Btn("sb-para…") { m.askSbPara() } }
                } }.flex(0.85)
            }.fixed(402)
        }
    }
}
struct SettingsTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let s = m.settings, rulesOnly = m.flag("llm.rules_only")
        let models = m.servers.flatMap { v in v.models.map { (v, $0) } }
        HStack(spacing: 12) {
            Flex(axis: .vertical, spacing: 12) {
                Panel("LOCAL MODELS", "OPTIONAL") { VStack(alignment: .leading, spacing: 8) {
                    Lines(models.count + 1 + (models.isEmpty ? 1 : 0)) { i in
                        if i == 0 { Choice("Rules only", rulesOnly, "no model needed", round: true) { m.settings.set("llm.rules_only", .bool(true)); m.touch() } }
                        else if models.isEmpty { Line(m.checked ? "No local model was found" : "Not checked yet", m.checked ? "optional" : "", tone: .muted) }
                        else { let (v, n) = models[i - 1], fit = m.fits(n); Choice(n, !rulesOnly && s["llm.model"].text == n, fit.0, round: true, tone: fit.1) { m.useModel(v, n) } }
                    }
                    Text("SERVERS, IN ORDER").font(.mono(11.5, .semibold)).foregroundStyle(p.mu)
                    VStack(spacing: 0) { server("Ollama", "on this Mac"); server("LM Studio", "on this Mac"); server("Another Mac on your network", "connected", last: true) }.frame(height: 90)
                    ViewThatFits(in: .horizontal) { serverButtons("Test connection", "Add server…"); serverButtons("Test", "Add…") }
                } }.flex(1.5)
                Panel("SWAP PROTECTION", "PROTECTS THE SSD") { VStack(spacing: 0) { Choice("On for every model task", m.flag("swap.enabled")) { m.toggle("swap.enabled") }; edit("Warn after swap grows by", "\(Int(s["swap.warn_mb"].num ?? 512)) MB", swap); edit("Stop after swap grows by", "\(Int(s["swap.stop_mb"].num ?? 1024)) MB", swap, last: true) } }.flex(0.75)
            }
            Flex(axis: .vertical, spacing: 12) {
                Panel("SCANNING") { VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) {
                        Choice("Read text inside files", m.flag("scan.extract")) { m.toggle("scan.extract") }; Choice("Read text in pictures", m.flag("scan.ocr"), "OCR") { m.toggle("scan.ocr") }; Choice("Include hidden files", m.flag("scan.include_hidden")) { m.toggle("scan.include_hidden") }; Choice("Reuse unchanged results", m.flag("scan.cache")) { m.toggle("scan.cache") }
                        edit("Tidy folder depth", (s["tidy.depth"].int ?? 0) == 0 ? "no limit" : "\(s["tidy.depth"].int!)") { m.form = m.settingsForm("Tidy folder depth", "How many folder levels a tidy looks at. 0 means no limit.", [("LEVELS", "tidy.depth")], number: true) }; Line("Ignore patterns", "\(m.snap.ignore.count)", last: true)
                    }
                    Btn("Edit ignore patterns…") { m.editIgnore() }.disabled(m.ws == nil)
                } }.flex(1.3)
                Panel("KEPT TOGETHER", "NEVER SPLIT OR RENAMED INSIDE") { VStack(spacing: 0) { Choice("Code projects", m.flag("protect.projects")) { m.toggle("protect.projects") }; Choice("Notes vaults", m.flag("protect.vaults")) { m.toggle("protect.vaults") }; Choice("App and photo bundles", m.flag("protect.bundles")) { m.toggle("protect.bundles") }; Line("Found in this folder", "\(m.plan?.report["protected"].arr.count ?? 0)", last: true) } }.flex(0.95)
            }
            Flex(axis: .vertical, spacing: 12) {
                Panel("APPEARANCE") { VStack(alignment: .leading, spacing: 12) {
                    Para("System follows macOS: Nestora Dark when macOS is dark, Nestora Light when macOS is light. System never resolves to HUDdy or HUDdy Slate.")
                    VStack(alignment: .leading, spacing: 4) { themeRow(0..<4); themeRow(4..<5) }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading) }.flex(1)
                Panel("APPLYING", "THIS MAC") { VStack(spacing: 0) { let copy = s["apply_mode"].text != "in-place"; Choice("Proposals: build a separate copy", copy, round: true) { m.settings.set("apply_mode", .string("copy")); m.touch() }; Choice("Proposals: change in place", !copy, round: true) { m.settings.set("apply_mode", .string("in-place")); m.touch() }; Line("Reviewed tidy plans", "in place"); Line("Dry run before every apply", "always", tone: .good, last: true) } }.flex(1.05)
                Panel("COMMAND-LINE HELPER", "INCLUDED") { VStack(alignment: .leading, spacing: 8) { Box { Text("nestora scan \"Sample Archive\"").font(.mono(12.6)).frame(maxWidth: .infinity, alignment: .leading) }; Para("Runs the same checks from Terminal. There is no web view."); HStack(spacing: 8) { Btn("Install helper…") { m.installHelper() }; Btn("Check this Mac…") { m.doctor() } } } }.fixed(168)
            }
        }
    }
    func serverButtons(_ test: String, _ add: String) -> some View { HStack(spacing: 8) { Btn(test) { m.testServers() }; Btn(add) { m.addServer() }; Btn("Help") { m.message = ("Local models are optional", ModelServer.guidance) } }.fixedSize() }
    func swap() { m.form = m.settingsForm("Swap protection", "Growth in megabytes since a model task began. A stopped task can be continued.", [("WARN AFTER", "swap.warn_mb"), ("STOP AFTER", "swap.stop_mb")], number: true) }
    func edit(_ a: String, _ b: String, _ f: @escaping () -> Void, last: Bool = false) -> some View { Button(action: f) { Line(a, b, last: last) }.buttonStyle(.plain) }
    func edit(_ a: String, _ b: String, _ f: @escaping () -> Void) -> some View { edit(a, b, f, last: false) }
    func server(_ n: String, _ ok: String, last: Bool = false) -> some View {
        let f = m.servers.first { $0.name == n } ?? (n.hasPrefix("Another") ? m.servers.first { !["Ollama", "LM Studio"].contains($0.name) } : nil), unset = n.hasPrefix("Another") && m.settings["llm.lan_url"].text.isEmpty
        return Line(last: last) { HStack(spacing: 10) { Dot(f?.reachable ?? false ? .good : .muted); Text(n) } } end: { Note(f?.reachable ?? false ? ok : unset ? "not set" : m.checked ? "not running" : "not checked") }
    }
    /// The theme choices as a macOS segmented control: System (default), Dark, Light and HUDdy, with HUDdy Slate below.
    func themeRow(_ range: Range<Int>) -> some View {
        HStack(spacing: 2) {
            ForEach(range, id: \.self) { i in let c = Palette.choices[i], on = m.themeChoice == c.id
                Button { m.chooseTheme(c.id) } label: {
                    Text(c.name).font(.ui(13.5, on ? .semibold : .regular)).foregroundStyle(on ? (p.mac ? p.tx : p.pt) : p.t2).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(height: 26)
                        .background { if on { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.mac ? (p.id == "light" ? Color.white : p.bs.opacity(0.75)) : p.pri) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(c.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(2).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.mac ? p.sf.opacity(0.7) : p.sf)).overlay { if !p.mac { RoundedRectangle(cornerRadius: 8).strokeBorder(p.bd) } }
    }
}
