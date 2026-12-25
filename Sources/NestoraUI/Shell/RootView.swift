// The window: title bar, tabs, folder tree, status row, the chosen tab, and the status bar.
import SwiftUI
import NestoraCore

public struct RootView: View {
    @ObservedObject var m: AppModel
    var lights = false   // pictures draw the window buttons that a real window already has
    public init(_ m: AppModel, lights: Bool = false) { self.m = m; self.lights = lights }
    public var body: some View {
        let p = m.palette
        let _ = (Look.mac = p.mac)
        VStack(spacing: 0) {
            TitleBar(m: m, lights: lights)
            Header(m: m)
            HStack(spacing: 0) {
                Sidebar(m: m).frame(width: 262)
                p.bd.frame(width: 1)
                VStack(spacing: 0) {
                    HStack(spacing: 9) { Strip(m: m) }.padding(.horizontal, 13).frame(height: 43)
                    p.bd.frame(height: 1)
                    page.padding(.horizontal, 13).padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            StatusBar(m: m)
        }
        .background { if p.mac { ZStack { Backdrop(); p.win.opacity(p.veil) } } else { p.win } }
        .background { WindowGlass(mac: p.mac, opaque: p.win) }
        .overlay { if m.reviewing, m.plan != nil { ReviewSheet(m: m) } }
        .overlay { if let f = m.form { FormSheet(m: m, form: f) } }
        .overlay { if let t = m.message { MessageSheet(m: m, title: t.title, text: t.text) } }
        .environment(\.pal, p).foregroundStyle(p.tx).tint(p.ac).preferredColorScheme(p.mac && p.id == "light" ? .light : .dark)
        .dropDestination(for: URL.self) { u, _ in guard let f = u.first(where: \.hasDirectoryPath) else { return false }; m.openFolder(f.path); return true }
    }
    @ViewBuilder var page: some View {
        if m.ws == nil && ![.settings, .naming].contains(m.tab) { FirstOpen(m: m) }
        else {
            switch m.tab {
            case .actions: ActionsTab(m: m); case .space: SpaceTab(m: m); case .graph: GraphTab(m: m); case .details: DetailsTab(m: m); case .compare: CompareTab(m: m); case .dryRun: DryRunTab(m: m)
            case .strategies: StrategiesTab(m: m); case .insights: InsightsTab(m: m); case .search: SearchTab(m: m); case .log: LogTab(m: m); case .checks: ChecksTab(m: m); case .naming: NamingTab(m: m); case .deep: DeepTab(m: m); case .settings: SettingsTab(m: m)
            }
        }
    }
}
struct TitleBar: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    let lights: Bool
    var body: some View {
        ZStack {
            p.mac ? Color.clear : p.bar
            Text("Nestora" + (m.ws.map { " — " + $0.root.baseName } ?? "")).font(.ui(13.5, .semibold)).foregroundStyle(p.t2)
            HStack(spacing: 6) {
                if lights { HStack(spacing: 9) { ForEach([0xff5f57, 0xfebc2e, 0x28c840], id: \.self) { c in Circle().fill(Color(red: Double(c >> 16) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255)).frame(width: 12, height: 12) } }.padding(.leading, 16) }
                Spacer()
            }.padding(.trailing, 12)
        }.frame(height: 33).overlay(alignment: .bottom) { p.bd.frame(height: 1).offset(y: 1) }.padding(.bottom, 1)
    }
}
struct Logo: View {
    @Environment(\.pal) private var p
    var body: some View {
        Canvas { c, s in
            c.scaleBy(x: s.width / 40, y: s.height / 40)
            let r = Path(roundedRect: CGRect(x: 1, y: 1, width: 38, height: 38), cornerRadius: 9)
            c.fill(r, with: .color(p.sf)); c.stroke(r, with: .color(p.bs))
            var a = Path(); a.addLines([.init(x: 7, y: 12), .init(x: 16, y: 12), .init(x: 19, y: 15), .init(x: 33, y: 15), .init(x: 33, y: 32), .init(x: 7, y: 32)]); a.closeSubpath()
            var b = Path(); b.addLines([.init(x: 12, y: 19), .init(x: 18, y: 19), .init(x: 20, y: 21), .init(x: 28, y: 21), .init(x: 28, y: 28), .init(x: 12, y: 28)]); b.closeSubpath()
            c.stroke(a, with: .color(p.ac), lineWidth: 2); c.stroke(b, with: .color(p.cy), lineWidth: 2); c.fill(Path(CGRect(x: 18, y: 23.5, width: 4.5, height: 2.6)), with: .color(p.am))
        }.frame(width: 40, height: 40).accessibilityHidden(true)
    }
}
struct Header: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var body: some View {
        HStack(spacing: 11) {
            Logo()
            VStack(alignment: .leading, spacing: 0) { Text("Nestora").font(.ui(22, .bold)).kerning(-0.4); Note("File organizer") }.fixedSize().frame(width: 118, alignment: .leading)
            ViewThatFits(in: .horizontal) { tabs(12.5, 10); tabs(12, 7.5); tabs(11, 5); tabs(10, 3) }.frame(maxWidth: .infinity)
            VStack(alignment: .trailing, spacing: 1) { Text("MODEL").font(.mono(11.5, .semibold)).foregroundStyle(p.mu); HStack(spacing: 5) { Dot(.good); Text(m.modelName).font(.ui(13, .bold)).lineLimit(1) } }.frame(width: 104, alignment: .trailing)
        }.padding(.horizontal, 16).frame(height: 59).overlay(alignment: .bottom) { p.bd.frame(height: 1).offset(y: 1) }.padding(.bottom, 1)
    }
    func tabs(_ size: CGFloat, _ pad: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { t in
                if t == .checks { p.bs.frame(width: 1, height: 20).padding(.horizontal, 4) }
                Button { m.tab = t; if t == .settings, !m.checked, m.stand == nil { m.checkServers() } } label: {
                    Text(p.mac ? t.title : t.rawValue).font(p.mac ? .ui(size, m.tab == t ? .semibold : .regular) : .mono(size, .semibold)).foregroundStyle(p.mac && m.tab == t ? .white : m.tab == t ? p.ac : p.t2).fixedSize().padding(.horizontal, pad).padding(.vertical, 8)
                        .background { if p.mac && m.tab == t { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.ac) } }
                        .overlay(alignment: .bottom) { if m.tab == t && !p.mac { p.ac.frame(height: 3) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(m.tab == t ? [.isSelected] : []).accessibilityIdentifier("tab-\(t.rawValue)")
            }
        }
    }
}
struct Sidebar: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    struct RowItem: Identifiable { let id: String, depth: Int, name: String, count: Int?, open: Bool?, pick: Pick }
    var root: FolderNode? { m.showProposal ? m.snap.chosen.flatMap { m.snap.nodes[$0] } ?? m.snap.current : m.snap.current }
    var rows: [RowItem] {
        guard let r = root else { return [] }
        var out: [RowItem] = []
        let f = m.filter.trimmed.lowercased()
        func walk(_ n: FolderNode, _ d: Int) {
            if out.count > 4000 { return }
            let isOpen = m.open.contains(n.path) || !f.isEmpty
            let at = out.count
            out.append(.init(id: "d" + n.path, depth: d, name: n.name, count: n.count, open: n.folders.isEmpty && n.files.isEmpty ? nil : isOpen, pick: .folder(n.path)))
            if isOpen {
                n.folders.forEach { walk($0, d + 1) }
                for x in n.files where f.isEmpty || x.name.lowercased().contains(f) { out.append(.init(id: "f" + x.id, depth: d + 1, name: x.name, count: nil, open: nil, pick: .file(x.id))) }
            }
            if !f.isEmpty, out.count == at + 1, !n.name.lowercased().contains(f) { out.removeLast() }
        }
        walk(r, 0)
        return out
    }
    var foot: String {
        guard let t = m.snap.tree else { return "" }
        if m.showProposal, let c = m.snap.chosen, let s = m.snap.measures[c] { return "\(t.files.count) files · \(s.folders) folders\n\(s.moved) moved · \(t.files.count - s.moved) stay" }
        return "\(t.files.count) files · \(t.dirs.count) folders · \(sizeText(t.totalSize))\n\(t.bundles.count) kept-together folder\(t.bundles.count == 1 ? "" : "s")"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text("FOLDER").font(.mono(11.5, .semibold)).foregroundStyle(p.ac); Spacer(); if m.snap.tree != nil { Segments(["CURRENT", "PROPOSAL"], m.showProposal ? 1 : 0) { i in if i == 1, m.snap.chosen == nil { m.message = ("Proposal", "There is no proposal yet. Make one on the Strategies tab, or press P.") } else { m.showProposal = i == 1; m.open.formUnion((root?.folders ?? []).prefix(5).map(\.path)) } } } }
            if m.snap.tree == nil {
                Box { Text(m.busy == nil ? "No folder open.\n\nThe folder tree appears\nhere after a scan." : "Reading the folder…").font(.ui(14)).foregroundStyle(p.t2).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                Field("Filter this tree", text: $m.filter, icon: true, size: 12.6)
                let list = rows
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(list) { r in
                            HStack(spacing: 6) {
                                Text(r.open == nil ? "" : r.open! ? "▼" : "▶").font(.system(size: 8)).foregroundStyle(p.ac).frame(width: 9)
                                Text(r.name).font(.ui(13.2, r.count == nil ? .regular : .semibold)).foregroundStyle(r.count == nil ? p.t2 : p.tx).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if let c = r.count { Note("\(c)") }
                            }.padding(.leading, 4 + CGFloat(r.depth) * 15).padding(.trailing, 6).frame(height: 23.5)
                                .background(alignment: .leading) { if r.pick == m.pick { p.sel.overlay(alignment: .leading) { p.ac.frame(width: 3) } } }.contentShape(Rectangle())
                                .onTapGesture { m.pick = r.pick; if case .folder(let f) = r.pick { if m.open.contains(f) { m.open.remove(f) } else { m.open.insert(f) } } }
                        }
                    }
                }.scrollIndicators(list.count > 22 ? .automatic : .never)
                p.bd.frame(height: 1)
                Text(foot).font(.mono(12)).foregroundStyle(p.t2).lineSpacing(2)
            }
            HStack(spacing: 8) { Btn("Open folder…", "", m.ws == nil ? .primary : .plain) { m.chooseFolder() }.disabled(!m.idle); Btn("Rescan", "", wide: true) { m.rescan() }.disabled(m.ws == nil || !m.idle) }
        }.padding(.horizontal, 12).padding(.vertical, 11).background(p.mac ? p.dim.opacity(0.35) : p.dim)
    }
}
struct StatusBar: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    var items: [(String, String, Color)] {
        _ = m.tick
        let mem = m.stand?.memory ?? Memory.text, swap = m.stand?.swap ?? SwapGuard.usedMB(), id = m.plan?.report["identical"]["totals"]
        let extra = id?["extras"].int ?? 0, copies = m.showProposal ? m.settings["apply_mode"].text != "in-place" : m.copyMode || (m.plan.map { !$0.method.isEmpty && $0.method != "rules-first" } ?? false) && m.settings["apply_mode"].text != "in-place"
        let n = m.showProposal ? m.snap.proposals.firstIndex { $0.id == m.snap.chosen } : nil
        let op = m.busy.map { "\($0.phase.isEmpty ? $0.name : $0.phase)\($0.total > 0 ? " \($0.done * 100 / max(1, $0.total))%" : "")" } ?? (m.ws == nil ? "waiting for a folder" : m.dry != nil ? "dry run passed" : "idle")
        return [("MODEL", m.modelName.prefix(1).lowercased() + m.modelName.dropFirst(), p.ac), ("RAM", mem, p.ac), ("METHOD", m.ws == nil ? "–" : m.snap.algorithm, p.ac), ("NAMING", m.ws?.naming.label ?? "–", p.ac), ("SWAP", swap.map { "\(Int($0)) MB · warn +\(Int(m.settings["swap.warn_mb"].num ?? 512))" } ?? "unknown", p.gn),
                ("IDENT", m.plan == nil ? "–" : extra == 0 ? "none" : "\(extra) extra → \(m.identical == "trash" ? "Trash" : "_Duplicates")", p.ac), ("APPLY", copies ? "copy" : "in place", p.am),
                ("PROPOSAL", m.snap.tree == nil ? "–" : m.part.map { "part \($0)" } ?? n.map { "\(nick(m.snap.proposals[$0])) \($0 + 1)/\(m.snap.proposals.count)" } ?? "tidy", p.ac), ("PENDING", "\(m.plan?.count(.pending) ?? 0)", p.am), ("OP", op, p.ac)]
    }
    var body: some View {
        HStack(spacing: 15) { ForEach(items.indices, id: \.self) { i in let x = items[i]; HStack(spacing: 5) { Text(x.0).font(.mono(11.8, .bold)).foregroundStyle(x.2); Text(x.1).font(.mono(11.8)).foregroundStyle(p.t2) }.lineLimit(1).fixedSize() } }
            .padding(.horizontal, 14).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).frame(height: 31).background(p.mac ? Color.clear : p.bar).clipped().overlay(alignment: .top) { p.bd.frame(height: 1) }.padding(.top, 1)
    }
}
enum Memory {
    static var text: String {
        var s = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } } == KERN_SUCCESS
        let all = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard ok else { return "\(Int(all)) GB" }
        let free = Double(UInt64(s.free_count) + UInt64(s.inactive_count) + UInt64(s.purgeable_count)) * Double(getpagesize()) / 1_073_741_824
        return "\(Int(free.rounded())) of \(Int(all)) GB free"
    }
}
func sizeText(_ n: Int) -> String {
    if n < 1000 { return "\(n) B" }
    var v = Double(n) / 1000
    for u in ["KB", "MB", "GB"] { if v < 1000 || u == "GB" { return v < 10 && u != "KB" ? String(format: "%.1f %@", v, u) : "\(Int(v.rounded())) \(u)" }; v /= 1000 }
    return ""
}
/// A drawing from the core shown in the window, with colours from the theme.
struct Sketch: View {
    @Environment(\.pal) private var p
    let drawing: Drawing, glow: Bool
    init(_ d: Drawing, glow: Bool = true) { drawing = d; self.glow = glow }
    var body: some View {
        Canvas { c, s in
            if glow { c.fill(Path(CGRect(origin: .zero, size: s)), with: .radialGradient(Gradient(colors: [p.ac.opacity(0.11), .clear]), center: CGPoint(x: s.width / 2, y: s.height / 2), startRadius: 0, endRadius: max(s.width, s.height) * 0.6)) }
            for k in drawing.marks { paint(k, &c) }
        }
    }
    func paint(_ k: Drawing.Mark, _ c: inout GraphicsContext) {
        switch k {
        case .line(let a, let b, let t, let w, let al): var q = Path(); q.move(to: a); q.addLine(to: b); c.stroke(q, with: .color(p.tint(t).opacity(al)), lineWidth: w)
        case .curve(let a, let b, let d, let e, let t, let w, let al): var q = Path(); q.move(to: a); q.addCurve(to: e, control1: b, control2: d); c.stroke(q, with: .color(p.tint(t).opacity(al)), lineWidth: w)
        case .dot(let o, let r, let t, let al, _): c.fill(Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)), with: .color(p.tint(t).opacity(al)))
        case .text(let o, let s, let z, let b, let t, let mid): c.draw(Text(s).font(.mono(z, b ? .bold : .medium)).foregroundStyle(p.tint(t)), at: o, anchor: mid ? .center : .leading)
        case .tag(let r, let s, let z, let b, let on):
            let q = Path(roundedRect: r, cornerRadius: 3)
            c.fill(q, with: .color(p.win.opacity(0.78))); if on { c.stroke(q, with: .color(p.ac), lineWidth: 1.5) }
            c.draw(Text(s).font(.mono(z, b ? .bold : .medium)).foregroundStyle(p.tx), at: CGPoint(x: r.minX + 4, y: r.midY), anchor: .leading)
        }
    }
}
