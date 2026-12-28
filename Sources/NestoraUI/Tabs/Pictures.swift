// 3D, Graph, Details, Compare and Dry run.
import SwiftUI
import NestoraCore

struct SpaceTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var sel: String { switch m.pick { case .file(let i): "f:" + i; case .folder(let f): f.isEmpty ? "/" : f; case .none: "" } }
    var body: some View {
        let s = m.snap, chosen = s.proposals.first { $0.id == s.chosen }, rest = ([chosen].compactMap { $0 } + s.proposals.filter { $0.id != s.chosen }).prefix(m.ups == 1 ? 1 : m.ups - 1)
        Flex(axis: .vertical, spacing: 12) {
            HStack(spacing: 12) {
                if m.ups > 1 || rest.isEmpty, let c = s.current { Panel("CURRENT", "\(s.tree?.dirs.count ?? 0) FOLDERS", inset: false, extra: { Pill(.plain, "NOW") }) { Stage3D(m: m, node: c, selected: sel) } }
                ForEach(Array(rest)) { q in
                    if let n = s.nodes[q.id] { Panel(nick(q).uppercased(), "\(s.measures[q.id]?.folders ?? 0) FOLDERS", inset: false, extra: { if q.id == s.chosen { Pill(.accent, "CHOSEN") } else { Btn("Choose") { m.choose(q.id) } } }) { Stage3D(m: m, node: n, selected: sel) } }
                }
                if rest.isEmpty, m.ups > 1 { Panel("PROPOSALS", "NONE YET") { VStack(spacing: 12) { Spacer(); Text("Make proposals to compare them here.").font(.ui(14)).foregroundStyle(p.t2); Btn("Generate proposals", "P", .primary) { m.generate() }.disabled(!m.ready); Spacer() }.frame(maxWidth: .infinity) } }
            }.flex(1)
            HStack(spacing: 12) {
                Panel("SELECTED", m.pickedFile != nil ? "FILE" : m.pick == .none ? "NOTHING" : "FOLDER") { VStack(spacing: 0) { ForEach(picked.indices, id: \.self) { i in Line(picked[i].0, picked[i].1, last: i == picked.count - 1) } } }
                Panel("WHAT CHANGES", chosen.map { nick($0).uppercased() } ?? "NO PROPOSAL") { if let c = chosen, let x = s.measures[c.id] { VStack(spacing: 0) { Line("Moved", "\(x.moved)"); Line("Stay where they are", "\(x.files - x.moved)"); Line("Renamed", "\(x.renamed)", last: true) } } else { Empty("Choose a proposal first.") } }
                Panel("LEGEND") { VStack(spacing: 0) { Line("Large points are folders", "label shows files inside"); Line("Small points are files", "click to select"); Line("Colour is the top folder", "as in Graph", last: true) } }
            }.fixed(142)
        }
    }
    var picked: [(String, String)] {
        let s = m.snap
        if let f = m.pickedFile { return [(f.name, sizeText(f.size)), ("Now in", f.parent.isEmpty ? "top" : f.parent), ("Would be in", s.proposal?.targets[f.id]?.parentRel ?? "–")] }
        guard case .folder(let path) = m.pick else { return [("Click a folder or a file", ""), ("to see where it is", ""), ("and where it would go", "")] }
        let inside = s.proposal?.files(under: path) ?? []
        if m.snap.current?.find(path) == nil || m.showProposal { var c = Counter(); for i in inside { c.add(s.tree?.byID[i]?.parent ?? "") }; return [(path.isEmpty ? "Whole folder" : path.baseName, "\(path.isEmpty ? s.tree?.files.count ?? 0 : inside.count) files"), ("In the proposal", path.isEmpty ? "top" : path), ("Came mostly from", c.mostCommon.first.map { $0.0.isEmpty ? "top" : $0.0 } ?? "–")] }
        return [(path.isEmpty ? "Whole folder" : path.baseName, "\(s.current?.find(path)?.count ?? 0) files"), ("Now", path.isEmpty ? "top" : path), ("Folders inside", "\(s.current?.find(path)?.folders.count ?? 0)")]
    }
}
/// One turning view. All of them share the camera, so they move together.
struct Stage3D: View {
    @ObservedObject var m: AppModel
    let node: FolderNode, selected: String
    @State private var last: CGSize?
    private let graph: Graph3D
    init(m: AppModel, node: FolderNode, selected: String) { self.m = m; self.node = node; self.selected = selected; graph = Graph3D(node) }
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !m.spinning)) { t in
                let d = graph.draw(size: g.size, camera: cam(t.date), selected: selected)
                Sketch(d).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        let o = last ?? .zero, dx = v.translation.width - o.width, dy = v.translation.height - o.height
                        last = v.translation
                        if NSEvent.modifierFlags.contains(.shift) { m.camera.pan.width += dx; m.camera.pan.height += dy } else { m.camera.yaw += dx * 0.008; m.camera.pitch = max(-1.5, min(1.5, m.camera.pitch + dy * 0.008)) }
                    }.onEnded { v in
                        last = nil
                        if hypot(v.translation.width, v.translation.height) < 4, let h = d.hit(v.location) { m.pick = h.hasPrefix("f:") ? .file(String(h.dropFirst(2))) : .folder(h == "/" ? "" : h) }
                    })
                    .background(ScrollCatcher { m.camera.zoom = max(0.3, min(6, m.camera.zoom * (1 + $0 * 0.01))) })
            }
        }.accessibilityLabel("3D picture of \(node.name), \(node.count) files")
    }
    func cam(_ t: Date) -> Camera { var c = m.camera; if m.spinning { c.yaw += t.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1200) * 0.35 }; return c }
}
struct ScrollCatcher: NSViewRepresentable {
    let f: (Double) -> Void
    final class V: NSView {
        var f: ((Double) -> Void)?, monitor: Any?
        override func viewDidMoveToWindow() {
            if let x = monitor { NSEvent.removeMonitor(x); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
                guard let s = self, e.window === s.window, s.bounds.contains(s.convert(e.locationInWindow, from: nil)) else { return e }
                s.f?(e.type == .magnify ? e.magnification * 100 : e.scrollingDeltaY); return nil
            }
        }
        deinit { if let x = monitor { NSEvent.removeMonitor(x) } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.f = f; return v }
    func updateNSView(_ v: V, context: Context) { v.f = f }
}
struct GraphTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let s = m.snap, node = m.graphShows == "current" ? s.current : s.nodes[m.graphShows] ?? s.current
        Flex.across(spacing: 12) {
            if m.graphMode != 2, let n = node {
                Panel("2D GRAPH", "LINE WIDTH = FILES", inset: false, extra: { Note("Zoom \(Int(m.graphZoom * 100))%") }) {
                    GeometryReader { g in
                        let d = Graph2D.draw(n, size: g.size, zoom: m.graphZoom, selected: { if case .folder(let f) = m.pick { return f.isEmpty ? "/" : f }; return "" }())
                        Sketch(d).contentShape(Rectangle()).onTapGesture { q in if let h = d.hit(q) { m.pick = .folder(h == "/" ? "" : h) } }.background(ScrollCatcher { m.graphZoom = max(0.5, min(4, m.graphZoom * (1 + $0 * 0.01))) })
                    }
                }.flex(1.55)
            }
            if m.graphMode != 1, let n = node { Panel("TREE", "\(m.graphShows == "current" ? "CURRENT" : n.name.prefix(14).uppercased()) · FILES PER FOLDER") { tree(n) }.flex(1) }
        }
    }
    func tree(_ r: FolderNode) -> some View {
        var list: [(FolderNode, Int)] = []
        func walk(_ n: FolderNode, _ d: Int) { for f in n.folders { list.append((f, d)); if d < 3 { walk(f, d + 1) } } }
        walk(r, 0)
        let most = Double(max(1, list.map { $0.0.count }.max() ?? 1))
        return Lines(list.count, minRow: 25, maxRow: 52) { i in
            let (n, d) = list[i]
            HStack(spacing: 10) {
                HStack(spacing: 7) { Circle().fill(p.tint(n.tint)).frame(width: 8, height: 8); Text(n.name).font(.ui(14, d == 0 ? .semibold : .regular)).foregroundStyle(d == 0 ? p.tx : p.t2).lineLimit(1) }.padding(.leading, CGFloat(d) * 18).frame(width: 178, alignment: .leading)
                GeometryReader { g in Capsule().fill(p.tint(n.tint).opacity(d == 0 ? 1 : 0.6)).frame(width: max(3, g.size.width * Double(n.count) / most), height: 10).frame(maxHeight: .infinity, alignment: .center) }
                Note("\(n.count)").frame(width: 34, alignment: .trailing)
            }.background(m.pick == .folder(n.path) ? p.sel : .clear).contentShape(Rectangle()).onTapGesture { m.pick = .folder(n.path) }
        }
    }
}
struct DetailsTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        if let f = m.pickedFile { file(f) }
        else if case .folder(let path) = m.pick, let n = (m.showProposal ? m.snap.chosen.flatMap { m.snap.nodes[$0] } : m.snap.current)?.find(path) { folder(n) }
        else { Panel("DETAILS", "FOLLOWS YOUR SELECTION") { Empty("Choose a file or a folder in the tree on the left, in 3D, in Graph or in Search.") } }
    }
    func kind(_ e: String) -> String { e.isEmpty ? "FILE" : e.uppercased() }
    func file(_ f: FileNode) -> some View {
        let x = m.snap.facts[f.id], to = m.snap.proposal?.targets[f.id], item = m.planIndex.map { m.plan!.items[$0] }, bad = Naming.issues(f.name), copies = (m.plan?.items ?? []).filter { $0.change == "identical" && ($0.src == f.rel || $0.keeper == f.rel) }
        let up = m.snap.current?.find(f.parent), after = to ?? item?.target
        func v<V: View>(_ y: V) -> AnyView { AnyView(y) }
        return Flex.across(spacing: 12) {
            Flex(axis: .vertical, spacing: 12) {
                Panel("FILE", "\(kind(f.ext)) · \(sizeText(f.size)) · MODIFIED \(f.mtime.prefix(10))") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.name).font(.ui(23, .bold)).lineLimit(1).truncationMode(.middle)
                        Pairs([("NOW", v(Text(f.rel).font(.mono(12.6)))), ("PROPOSED", v(Text(after == f.rel || after == nil ? "Stays as it is" : after!).font(.mono(12.6)).foregroundStyle(p.gn))), ("WHY", v(Text(to == nil ? item.map { [$0.whyName, $0.whySubfolder].filter { !$0.isEmpty }.joined(separator: " · ") } ?? "No change is proposed." : x?.reason ?? "").lineLimit(2))), ("NAME CHECK", v(Text(bad.isEmpty ? "Good on every system" : bad.joined(separator: ", ")).foregroundStyle(bad.isEmpty ? p.gn : p.am)))])
                    }
                }.flex(1.15)
                Panel("TEXT FOUND IN THE FILE", "FIRST PART · STAYS ON THIS MAC") { ScrollView { Text(f.excerpt.isEmpty ? "No text was found in this file." : f.excerpt).font(.mono(12.6)).foregroundStyle(p.t2).lineSpacing(6).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(11) }.background(RoundedRectangle(cornerRadius: 5).fill(p.sf)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.bd)) }.flex(1)
            }.flex(1.45)
            Flex(axis: .vertical, spacing: 12) {
                Panel("HOW IT WAS SORTED", (x?.engine ?? "").uppercased()) {
                    if let x { Pairs([("CATEGORY", v(Text(x.para))), ("TOPIC", v(Text(x.topic.isEmpty ? "None" : x.topic))), ("PROJECT", v(Text(x.project.isEmpty ? "None" : x.project))), ("KIND", v(Text(x.kind))), ("DATE", v(Text(x.date.isEmpty ? "None" : x.date))), ("DECIDED BY", v(Text(x.engine == "rules" ? "Rules" : x.engine == "you" ? "You" : "Local model"))),
                        ("CONFIDENCE", v(HStack(spacing: 8) { Bar(x.confidence, x.confidence >= 0.7 ? p.gn : p.am).frame(width: 130); Text(String(format: "%.2f", x.confidence)).font(.mono(12.6)) }))]) }
                }.flex(1.35)
                Panel("FILE FACTS", "METADATA") { Pairs([(f.meta["pages"].isNull ? "SIZE" : "PAGES", v(Text(f.meta["pages"].isNull ? "\(f.size) bytes" : f.meta["pages"].canonical))), ("COPIES", v(Text(copies.isEmpty ? "None found" : "\(copies.count) identical"))), ("TAGS", v(HStack(spacing: 6) { if x?.tags.isEmpty ?? true { Text("None") } else { ForEach(x!.tags.prefix(4), id: \.self) { Pill(.plum, $0) } } }))]) }.flex(0.75)
                Panel("ITS FOLDER", f.parent.isEmpty ? "TOP" : f.parent.baseName.uppercased()) { Pairs([("FILES BELOW", "\(up?.count ?? 0)"), ("DIRECT ITEMS", "\((up?.files.count ?? 0) + (up?.folders.count ?? 0)) · \(up?.files.count ?? 0) files, \(up?.folders.count ?? 0) folders")]) }.flex(0.6)
            }.flex(1)
        }
    }
    func folder(_ n: FolderNode) -> some View {
        Flex.across(spacing: 12) {
            Panel("FOLDER", n.path.isEmpty ? "TOP" : n.path) { if n.folders.isEmpty && n.files.isEmpty { Empty("This folder is empty.") } else { Table([Col("NAME"), Col("FILES", 90, right: true)], count: n.folders.count + n.files.count, pick: { i in m.pick = i < n.folders.count ? .folder(n.folders[i].path) : .file(n.files[i - n.folders.count].id) }) { i in i < n.folders.count ? [Cell(n.folders[i].name, plain: true), Cell("\(n.folders[i].count)")] : [Cell(n.files[i - n.folders.count].name, .plain), Cell("")] } } }.flex(1.45)
            Panel("ITS CONTENTS", "COUNTS") { VStack(spacing: 0) { Line("Files below", "\(n.count)"); Line("Direct files", "\(n.files.count)"); Line("Direct folders", "\(n.folders.count)", last: true) }.frame(maxHeight: 150) }.flex(1)
        }
    }
}
struct CompareTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let s = m.snap
        if s.proposals.isEmpty { Panel("COMPARE", "NO PROPOSALS YET") { VStack(spacing: 12) { Spacer(); Text("Generate a few proposals, or add one on the Strategies tab.").font(.ui(14)).foregroundStyle(p.t2); Btn("Generate proposals", "P", .primary) { m.generate() }.disabled(!m.ready); Spacer() }.frame(maxWidth: .infinity) } }
        else {
            Flex(axis: .vertical, spacing: 12) {
                Panel("COMPARE", "SELECT A ROW TO CHOOSE IT", extra: { if let c = s.chosen { Btn("Remove") { m.removeProposal(c) } } }) {
                    Table([Col("#", 44), Col("PROPOSAL"), Col("ALGORITHM", 170), Col("FOLDERS", 88, right: true), Col("TOP LEVEL", 100, right: true), Col("DEPTH", 74, right: true), Col("MOVED", 84, right: true), Col("RENAMED", 96, right: true), Col("LARGEST FOLDER", 134, right: true)], count: s.proposals.count, chosen: s.proposals.firstIndex { $0.id == s.chosen }, maxRow: 62, pick: { m.choose(s.proposals[$0].id) }) { i in
                        let q = s.proposals[i], x = s.measures[q.id] ?? Proposal.Stats(), on = q.id == s.chosen
                        return [Cell(on ? "★" : "\(i + 1)", on ? .accent : .text), Cell { Text(q.label + (q.edits > 0 ? " · \(q.edits) edits" : "")).font(.mono(12.6, .bold)).lineLimit(1) }, Cell(q.groupedBy)] + [x.folders, x.topLevel, x.depth, x.moved, x.renamed, x.largest].map { Cell("\($0)") }
                    }
                }.flex(0.92)
                HStack(spacing: 12) {
                    let most = s.proposals.prefix(4).compactMap { s.nodes[$0.id]?.folders.map(\.count).max() }.max() ?? 1
                    ForEach(s.proposals.prefix(4)) { q in
                        let f = Array((s.nodes[q.id]?.folders ?? []).prefix(8)), on = q.id == s.chosen
                        Panel(nick(q).uppercased(), "\(s.nodes[q.id]?.folders.count ?? 0) TOP", chosen: on, extra: { if on { Pill(.accent, "CHOSEN") } }) {
                            VStack(spacing: 0) { ForEach(f) { n in HStack(spacing: 10) { Text(n.name).font(.ui(12.8)).lineLimit(1).frame(width: 104, alignment: .leading); Bar(Double(n.count) / Double(most), p.tint(n.tint)); Note("\(n.count)").frame(width: 28, alignment: .trailing) }.frame(maxHeight: 62) } }
                        }
                    }
                }.flex(1)
            }
        }
    }
}
struct DryRunTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        let q = m.plan, list = (q?.items ?? []).filter { $0.status == .accepted }, d = m.dry
        Flex.across(spacing: 12) {
            Panel("PLANNED CHANGES", "EXACTLY WHAT WAS REVIEWED") {
                if list.isEmpty { Empty("No change is accepted yet. Review the plan first (step 2 on Actions).") } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Table([Col("ACTION", 82), Col("FROM"), Col("TO"), Col("CHECK", 64)], count: list.count) { i in let x = list[i]; return [Cell(x.deletes ? "trash" : x.isDir && x.change == "folder" ? "folder" : x.src.parentRel == x.target.parentRel ? "rename" : "move"), Cell(x.src), Cell(x.deletes ? "Trash" : x.target), Cell(d == nil ? "–" : "✓", d == nil ? .muted : .good)] }
                        Note("\(list.count) changes · the list scrolls inside this card")
                    }
                }
            }.flex(1)
            Flex(axis: .vertical, spacing: 12) {
                Panel("\(list.count) CHANGES", "NOTHING HAS MOVED YET") { VStack(spacing: 0) {
                    Line("File names fixed", "\(list.filter { $0.change == "rename" }.count)"); Line("Folder names fixed", "\(list.filter { $0.change == "folder" && $0.isDir }.count)")
                    if list.contains(where: { $0.change.isEmpty || $0.change == "stray" || ($0.change == "folder" && !$0.isDir) }) { Line("Files moved", "\(list.filter { $0.change.isEmpty || $0.change == "stray" || ($0.change == "folder" && !$0.isDir) }.count)") }
                    Line("Identical copies → \(list.contains(where: \.deletes) ? "Trash" : "_Duplicates")", "\(list.filter { $0.change == "identical" }.count)"); Line("Sensitive files → _Sensitive_Data", "\(list.filter { $0.change == "sensitive" }.count)"); Line("Permanent deletions", "\(q?.permanentCount ?? 0)", tone: .good, last: true) } }.flex(1.05)
                Panel("CHECKS", d == nil ? "NOT RUN" : "ALL PASSED") { let t: Tone = d == nil ? .muted : .good; VStack(spacing: 0) { DotLine(t, "Plan matches its hash"); DotLine(t, d == nil ? "Files unchanged since the scan" : "All \(d!.checked) files unchanged since the scan"); DotLine(t, "No name collisions, nothing overwritten"); DotLine(t, "Everything stays inside the folder") } }.flex(0.88)
                Panel("APPLY") {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(spacing: 0) { Choice("In place", !m.copyMode, "can be undone", round: true) { m.copyMode = false }; Choice("Build a separate copy", m.copyMode, "original untouched", round: true) { m.copyMode = true } }
                        Para("A journal entry is saved before each move. An error or cancel rolls everything back.")
                        Flex.across(spacing: 8) { Btn("Cancel", "", .focus, wide: true) { m.dry = nil; m.dryHash = ""; m.selectTab(.organize, sub: 0) }.keyboardShortcut(.defaultAction).flex(1); Btn("Apply \(list.count) changes now", "", .warn, wide: true) { m.apply() }.disabled(d == nil || !m.idle).flex(1.4) }.frame(height: 30)
                    }
                }.fixed(222)
            }.fixed(358)
        }
    }
}
