// Strategies, Insights, Search, Log and Checks.
import SwiftUI
import NestoraCore

struct StrategiesTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    static let algorithms: [(String, String, String)] = [("rules", "Rules", "keywords, paths, dates"), ("llm", "Local model", "needs a model"), ("hybrid", "Hybrid", "rules, then model"), ("tfidf", "Clusters, TF-IDF", "k-means"), ("agglomerative", "Clusters, agglomerative", "TF-IDF"), ("embed", "Embedding clusters", "needs a model"), ("date", "Date events", "gaps over 3 days")]
    var body: some View {
        let s = m.snap.strategies, c = m.strategy, r = m.ranked
        let all: [(String, String, Double?, Double?, Double?, String)] = r ? s.map { ($0.id, $0.label, $0.score, $0.ruleScore, $0.modelScore, $0.naming) } : Strategies.candidates.map { ($0.id, $0.label, nil, nil, nil, $0.naming) }
        Flex.across(spacing: 12) {
            Panel(r ? "RANKING" : "STRATEGIES", r ? "FOR THIS FOLDER" : "PRESS RANK STRATEGIES TO SCORE THEM") {
                Table([Col("#", 36), Col("SCORE", 118), Col("STRATEGY"), Col("RULES", 62), Col("MODEL", 66), Col("NAMING", 160)], count: all.count, chosen: all.firstIndex { $0.0 == (m.strategyID.isEmpty ? c?.id ?? "para" : m.strategyID) }, pick: { m.strategyID = all[$0].0 }) { i in
                    let x = all[i], v = x.2.map { Int($0.rounded()) }
                    return [Cell("\(i + 1)"), Cell { HStack(spacing: 8) { Bar(Double(v ?? 0) / 100, (v ?? 0) > 70 ? p.gn : (v ?? 0) > 45 ? p.ac : p.mu).frame(width: 52); Text(v.map(String.init) ?? "–").font(.mono(12.6)) } }, Cell(x.1, plain: true), Cell(x.3.map { "\(Int($0.rounded()))" } ?? "–"), Cell(x.4.map { "\(Int($0.rounded()))" } ?? "–"), Cell(x.5)]
                }
            }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("WHY " + (c?.label.split(separator: "(").first.map { String($0).trimmed } ?? "").prefix(22).uppercased(), r ? "SCORE \(Int((c?.score ?? 0).rounded()))" : "NOT RANKED") {
                    if r, let c { VStack(alignment: .leading, spacing: 7) { ForEach(c.reasons.prefix(4), id: \.self) { x in HStack(alignment: .top, spacing: 10) { Dot(.good).padding(.top, 5); Text(x).font(.ui(13.4)).foregroundStyle(p.t2).lineLimit(2) } } } } else { Empty("Ranking starts only when you ask.") }
                }.fixed(158)
                Panel("ALGORITHM", "HOW FILES ARE GROUPED") { VStack(spacing: 0) { ForEach(Self.algorithms, id: \.0) { a in Choice(a.1, m.settings["algorithm"].text == a.0, a.2, round: true) { m.setAlgorithm(a.0) }.disabled(!m.ready || (["llm", "embed"].contains(a.0) && m.flag("llm.rules_only"))) } } }.flex(1.3)
                Panel("PROPOSALS", "\(m.snap.proposals.count) READY", extra: { if !m.ready || r { Btn("Add selected") { m.propose(m.strategyID.isEmpty ? c?.id ?? "para" : m.strategyID, then: nil) }.disabled(!m.ready) } }) {
                    if m.snap.proposals.isEmpty { Empty("None yet. Add a strategy, or press P for four at once.") } else { Lines(m.snap.proposals.count) { i in let q = m.snap.proposals[i]; Button { m.choose(q.id) } label: { Line(last: i == m.snap.proposals.count - 1) { HStack(spacing: 8) { if q.id == m.snap.chosen { Dot(.accent) }; Text(q.label) } } end: { Note(q.id == m.snap.chosen ? "chosen" : "\(i + 1)") } }.buttonStyle(.plain) } }
                }.flex(0.8)
            }.fixed(338)
        }
    }
}
struct InsightsTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    func find(_ q: String) { m.query = q; m.search(); m.selectTab(.explore, sub: 2) }
    var body: some View {
        if let s = m.snap.stats, let t = m.snap.tree {
            let id = m.plan?.report["identical"]["totals"] ?? [:], extra = id["extras"].int ?? 0
            Flex(axis: .vertical, spacing: 12) {
                HStack(spacing: 12) {
                    Tile(name: "ZERO-BYTE FILES", value: "\(s.zeroByte)", tone: s.zeroByte > 0 ? .warn : .good); Tile(name: "EMPTY FOLDERS", value: "\(s.empty.count)", tone: s.empty.isEmpty ? .good : .warn); Tile(name: "NOT PORTABLE NAMES", value: "\(s.badNames.count)", tone: s.badNames.isEmpty ? .good : .warn)
                    Tile(name: "NAMES OVER 80 CHARS", value: "\(s.longNames)", tone: s.longNames > 0 ? .warn : .good); Tile(name: "IDENTICAL COPIES", value: "\(extra)", tone: .plum); Tile(name: "DUPLICATE SPACE", value: sizeText(id["bytes"].int ?? 0), tone: .plum)
                }.fixed(62)
                Flex.across(spacing: 12) {
                    Panel("BY KIND", "FILES · SIZE") { Bars(items: s.kinds.prefix(7).map { ($0.name, $0.files, "\($0.files) · \(sizeText($0.bytes))") }, colors: [0, 3, 1, 4, 6, 2, 5], end: 104) { find("kind:\(s.kinds[$0].name)") } }.flex(1.25)
                    Panel("BY YEAR", "FROM CONTENT, NAME OR DATE") { years(s.years) }.flex(1)
                }.flex(1)
                Flex.across(spacing: 12) {
                    Panel("LARGEST FILES") { VStack(spacing: 0) { ForEach(s.largest.prefix(5).indices, id: \.self) { i in Button { find("name:\"\(s.largest[i].0.baseName)\"") } label: { Line(s.largest[i].0, sizeText(s.largest[i].1), last: i == 4) }.buttonStyle(.plain) } } }.flex(1.25)
                    Panel("TOP FILE TYPES") { Bars(items: s.extensions.prefix(5).map { ($0.0.isEmpty ? "none" : $0.0, $0.1, "\($0.1)") }, colors: [0], label: 70) { find("ext:" + s.extensions[$0].0.replacingOccurrences(of: ".", with: "")) } }.flex(1)
                    Panel("LAST SCAN", String(format: "%.1f S", (t.stats["walk_s"] ?? 0) + (t.stats["extract_s"] ?? 0))) { VStack(spacing: 0) { let read = Int(t.stats["extracted"] ?? 0), re = Int((t.stats["cached"] ?? 0) + (t.stats["reused"] ?? 0)); Line("Files read", "\(read)"); Line("Reused from the index", "\(re)"); Line("Skipped", "\(t.skipped)"); Line("Warnings", "\(m.log.filter { $0.level == .warn }.count)", last: true) } }.flex(0.9)
                }.flex(1)
            }
        } else { Panel("INSIGHTS") { Empty("Waiting for the scan.") } }
    }
    func years(_ y: [(String, Int)]) -> some View {
        let l = Array(y.sorted { $0.0 < $1.0 }.suffix(9)), most = Double(max(1, l.map(\.1).max() ?? 1))
        return HStack(alignment: .bottom, spacing: 18) { ForEach(l.indices, id: \.self) { i in
            Button { find("after:\(l[i].0)-01-01 before:\(l[i].0)-12-31") } label: { VStack(spacing: 4) { GeometryReader { g in VStack(spacing: 3) { Spacer(minLength: 0); Note("\(l[i].1)"); LinearGradient(colors: [p.ac, p.ac.opacity(0.35)], startPoint: .top, endPoint: .bottom).clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)).frame(height: max(3, (g.size.height - 20) * Double(l[i].1) / most)) }.frame(maxWidth: .infinity) }; Note(l[i].0) } }.buttonStyle(.plain)
        } }.padding(.horizontal, 12)
    }
}
struct SearchTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    static let words = [("ext:pdf", "file type"), ("kind:Images", "kind of file"), ("tag:todo", "has this tag"), ("size>2MB", "larger than"), ("after:2024", "newer than"), ("path:Photos", "in this folder"), ("dup:yes", "has a copy"), ("-draft", "leave out")]
    var body: some View {
        let h = m.hits, tags = m.tags
        Flex.across(spacing: 12) {
            Panel("RESULTS", m.query.isEmpty ? "TYPE A SEARCH AND PRESS RETURN" : "SORTED BY BEST MATCH") {
                if !m.searchError.isEmpty { Empty(m.searchError) } else if h.isEmpty { Empty(m.query.isEmpty ? Search.help : "No file matches.") } else {
                    Table([Col("FILE"), Col("KIND", 124), Col("SIZE", 90, right: true), Col("TAGS", 218)], count: h.count, chosen: h.firstIndex { m.pick == .file($0.id) }, pick: { m.pick = .file(h[$0].id) }) { i in
                        let f = h[i]
                        return [Cell(f.rel), Cell(m.snap.facts[f.id]?.kind ?? ""), Cell(sizeText(f.size)), Cell { HStack(spacing: 6) { ForEach((m.snap.facts[f.id]?.tags ?? []).prefix(3), id: \.self) { Pill(.plum, $0) } } }]
                    }
                }
            }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("SEARCH WORDS", "CLICK TO ADD") { VStack(spacing: 0) { ForEach(Self.words, id: \.0) { x in Button { m.query = (m.query.trimmed + " " + x.0).trimmed; m.search() } label: { Line(last: x.0 == "-draft") { Text(x.0).font(.mono(12.6)).foregroundStyle(p.ac) } end: { Note(x.1) } }.buttonStyle(.plain) } } }.flex(1.3)
                Panel("TAGS", "\(tags.count) IN USE") { if tags.isEmpty { Empty("No tags yet.") } else { ScrollView { Wrap(gap: 8) { ForEach(tags, id: \.0) { t in Button { m.query = "tag:" + t.0; m.search() } label: { Pill(.plum, "\(t.0) \(t.1)") }.buttonStyle(.plain) } }.frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never) } }.fixed(112)
                Panel("IGNORED", Scanner.ignoreFile.uppercased(), extra: { Btn("Edit…") { m.editIgnore() } }) { let g = m.snap.ignore; if g.isEmpty { Empty("Nothing is ignored.") } else { Lines(g.count) { i in Line(last: i == g.count - 1) { Text(g[i]).font(.mono(12.6)) } end: { Note(g[i].hasSuffix("/") ? "folder" : "pattern") } } } }.flex(0.62)
            }.fixed(300)
        }
    }
}
struct LogTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let l = Array(m.log.reversed().filter { switch m.logFilter { case 1: $0.level == .info || $0.level == .done; case 2: $0.level == .warn; case 3: $0.level == .error; default: true } }), h = m.snap.history
        Flex.across(spacing: 12) {
            Panel("ACTIVITY LOG", "THIS SESSION") { if l.isEmpty { Empty("Nothing here.") } else { Lines(l.count, minRow: 27, maxRow: 46) { i in
                let e = l[i], t: Tone = e.level == .error ? .bad : e.level == .warn ? .warn : e.level == .done ? .good : .accent
                HStack(spacing: 10) { Note(clock(e.time)).frame(width: 66, alignment: .leading); Text(e.level == .done ? "INFO" : e.level.rawValue.uppercased()).font(.mono(12.6)).foregroundStyle(p.tone(t)).frame(width: 48, alignment: .leading); Text(e.text).font(.ui(13.4)).lineLimit(1).help(e.text).textSelection(.enabled); Spacer(minLength: 0) }.frame(maxHeight: .infinity).overlay(alignment: .bottom) { if i < l.count - 1 { p.bd.opacity(0.55).frame(height: 1) } }
            } } }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("HISTORY", "APPLIED PLANS") { if h.isEmpty { Empty("Nothing has been applied here yet.") } else { Lines(h.count, minRow: 50, maxRow: 84) { i in
                    let e = h[i], copy = e.mode == "copy"
                    Line(last: i == h.count - 1) { VStack(alignment: .leading, spacing: 1) { Text(e.label).font(.ui(14, .bold)); Note("\(e.time.prefix(16)) · \(e.count) \(copy ? "files" : "changes")") } } end: { HStack(spacing: 8) { Pill(copy ? .accent : e.undone ? .plain : e.complete ? .good : .bad, copy ? "COPY" : e.undone ? "UNDONE" : e.complete ? "APPLIED" : "STOPPED"); if !copy, !e.undone { Btn("Undo…") { m.askUndo(e) }.disabled(!m.idle) } } }
                } } }.flex(1.05)
                Panel("RECOVERY", "AFTER A CRASH OR POWER LOSS") { VStack(alignment: .leading, spacing: 9) { Para("If an apply is interrupted, Nestora offers to finish restoring the folder the next time it opens."); Btn("Recover interrupted apply", "", m.snap.interrupted > 0 ? .warn : .plain) { m.recover() }.disabled(m.snap.interrupted == 0 || !m.idle) } }.fixed(138)
                Panel("WATCH FOLDER", "SUGGESTS ONLY", extra: { Button { m.setWatch(!m.flag("watch")) } label: { Pill(m.flag("watch") ? .good : .plain, m.flag("watch") ? "ON" : "OFF") }.buttonStyle(.plain).accessibilityLabel("Watch folder") }) {
                    if m.suggestions.isEmpty { Empty(m.flag("watch") ? "Waiting for new files. Nothing moves by itself." : "Turn this on to get a suggested place for each new file.") } else { Lines(m.suggestions.count, minRow: 44, maxRow: 70) { i in let x = m.suggestions[i], ago = Int(m.now.timeIntervalSince(x.when) / 60); Line(last: i == m.suggestions.count - 1) { VStack(alignment: .leading, spacing: 1) { Text(x.rel.baseName).font(.ui(14, .bold)); Note("Suggest: \(x.to)") } } end: { Note(ago < 1 ? "now" : "\(ago) min") } } }
                }.flex(0.85)
            }.fixed(392)
        }
    }
}
struct ChecksTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    @State private var row = 0
    var body: some View {
        let r = m.plan?.report ?? [:], g = r["identical"]["groups"].arr, tot = r["identical"]["totals"], sim = m.snap.similar
        Flex.across(spacing: 12) {
            Flex(axis: .vertical, spacing: 12) {
                Panel("IDENTICAL FILES", "SAME SHA-256 · \(g.count) GROUPS · \(sizeText(tot["bytes"].int ?? 0))") {
                    VStack(spacing: 8) {
                        if g.isEmpty { Empty("No identical files were found.") } else {
                            Table([Col("SIZE", 82, right: true), Col("COPIES", 70, right: true), Col("KEEP"), Col("EXTRA COPIES → \(m.identical == "trash" ? "TRASH" : "_DUPLICATES")")], count: g.count, chosen: min(row, g.count - 1), pick: { row = $0 }) { i in
                                let x = g[i], keep = keeper(x), rest = x["members"].strings.filter { $0 != keep }
                                return [Cell(sizeText(x["size"].int ?? 0)), Cell("\(x["members"].arr.count)"), Cell(keep), Cell((rest.first ?? "") + (rest.count > 1 ? "  +\(rest.count - 1)" : ""))]
                            }
                        }
                        HStack(spacing: 8) { Btn("Choose keeper…", "K") { if let i = m.plan?.items.first(where: { $0.group == g[min(row, g.count - 1)]["id"].text }) { m.nextKeeper(i.id) } }.disabled(g.isEmpty || !m.idle); Spacer(); Note("EXTRA COPIES GO TO"); Segments(["_DUPLICATES", "TRASH, THIS RUN ONLY"], m.identical == "trash" ? 1 : 0) { m.useTrash($0 == 1) }.disabled(!m.idle) }
                    }
                }.flex(1.75)
                Panel("SIMILAR NAMES", "CONTENT DIFFERS · FOR INFORMATION ONLY") { if sim.isEmpty { Empty("No similar names.") } else { Lines(sim.count) { i in Line(sim[i].map { m.snap.tree?.byID[$0]?.name ?? $0.baseName }.joined(separator: " · "), "\(sim[i].count) files", last: i == sim.count - 1) } } }.flex(0.72)
            }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("SENSITIVE FILES", "COUNTS ONLY") { VStack(alignment: .leading, spacing: 8) { VStack(spacing: 0) { ForEach(m.sensitive, id: \.0) { x in Line { HStack(spacing: 10) { Dot(x.1 > 0 ? .bad : .muted); Text(x.0) } } end: { Note("\(x.1)") } }; Line("Report only", "\(m.reportOnly)", last: true) }; Para("Proposed for a private _Sensitive_Data folder. Never deleted.") } }.flex(1.25)
                Panel("CLUTTER", "LISTED ONLY") { VStack(spacing: 0) { ForEach(m.clutter, id: \.0) { x in Line(x.0, "\(x.1)", last: x.0.hasPrefix("Names")) } } }.flex(0.9)
                Panel("STRAY FILES", "OFF BY DEFAULT") { VStack(alignment: .leading, spacing: 7) { VStack(spacing: 0) { Choice("Compare names", !m.strayMeaning, "no model", round: true) { m.strayMeaning = false }; Choice("Compare meaning", m.strayMeaning, "local model", round: true) { m.strayMeaning = true }.disabled(m.flag("llm.rules_only")) }; Btn("Suggest strays…") { m.suggestStrays() }.disabled(!m.ready) } }.flex(0.72)
            }.fixed(330)
        }
    }
    func keeper(_ g: JSON) -> String { m.plan?.items.first { $0.group == g["id"].text }?.keeper ?? g["keeper"].text }
}
