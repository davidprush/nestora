// The window: unified compact chrome, 6 condensed tabs, 212 pt auto-hiding virtualized folder rail, sub-pill strip, and status bar.
// Preserves 89e7725's exact Dark/Light blurred-transparency palette, colors, and interface background.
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
            UnifiedTopBar(m: m, lights: lights)
            HStack(spacing: 0) {
                if m.showSidebar {
                    Sidebar(m: m).frame(width: 212)
                    p.bd.frame(width: 0.5)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 8) { Strip(m: m) }.padding(.horizontal, 12).frame(height: 40)
                    p.bd.frame(height: 0.5)
                    page.padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            StatusBar(m: m, progress: m.progress)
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
        let allowWithoutFolder = m.tab == .ai || (m.tab == .rules && m.currentSubTab == 2) || (m.tab == .system && m.currentSubTab == 2)
        if m.ws == nil && !allowWithoutFolder {
            FirstOpen(m: m)
        } else {
            switch (m.tab, m.currentSubTab) {
            // 1. Organize: Actions | Compare | Dry Run
            case (.organize, 0): ActionsTab(m: m)
            case (.organize, 1): CompareTab(m: m)
            case (.organize, _): DryRunTab(m: m)
            // 2. Explore: Graph & 3D | Details | Search
            case (.explore, 0):
                if m.explore3D { SpaceTab(m: m) } else { GraphTab(m: m) }
            case (.explore, 1): DetailsTab(m: m)
            case (.explore, _): SearchTab(m: m)
            // 3. Dedupe & Clean: Duplicates | Insights | Deep Scan
            case (.dedupe, 0): DuplicatesTab(m: m)
            case (.dedupe, 1): InsightsTab(m: m)
            case (.dedupe, _): DeepTab(m: m)
            // 4. Rules & Watch: Rules | Watch & Sched | Naming
            case (.rules, 0): StrategiesTab(m: m)
            case (.rules, 1): WatchTab(m: m)
            case (.rules, _): NamingTab(m: m)
            // 5. AI & Budgets: Routing | Budgets & Cache | Privacy
            case (.ai, _): AIBudgetsTab(m: m)
            // 6. System: Activity & Undo | Checks | Settings
            case (.system, 0): LogTab(m: m)
            case (.system, 1): ChecksTab(m: m)
            case (.system, _): SettingsTab(m: m)
            }
        }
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
        }.frame(width: 26, height: 26).accessibilityHidden(true)
    }
}

/// Keynora-tightened unified top bar (48 pt + 40 pt sub-pill strip = 88 pt total chrome).
struct UnifiedTopBar: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    let lights: Bool
    var body: some View {
        HStack(spacing: 10) {
            if lights {
                HStack(spacing: 7) {
                    ForEach([0xff5f57, 0xfebc2e, 0x28c840], id: \.self) { c in
                        Circle().fill(Color(red: Double(c >> 16) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255)).frame(width: 11, height: 11)
                    }
                }.padding(.leading, 4)
            }
            Logo()
            Text("Nestora" + (m.ws.map { " — " + $0.root.baseName } ?? ""))
                .font(.ui(14, .semibold))
                .foregroundStyle(p.tx)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 110, maxWidth: 210, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                ForEach(Array(Tab.allCases.enumerated()), id: \.element) { idx, t in
                    Button { m.selectTab(t) } label: {
                        Text(p.mac ? t.title : t.rawValue)
                            .font(p.mac ? .ui(12.5, m.tab == t ? .semibold : .medium) : .mono(11.5, .semibold))
                            .foregroundStyle(p.mac && m.tab == t ? .white : m.tab == t ? p.ac : p.t2)
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background {
                                if p.mac && m.tab == t {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.ac)
                                }
                            }
                            .overlay(alignment: .bottom) { if m.tab == t && !p.mac { p.ac.frame(height: 2.5) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(t.title) (⌘\(idx + 1))")
                    .accessibilityAddTraits(m.tab == t ? [.isSelected] : [])
                    .accessibilityIdentifier("tab-\(t.rawValue)")
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.mac ? p.sf.opacity(0.55) : p.dim))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(p.bd, lineWidth: 0.5))
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { m.toggleSidebar() } label: {
                    Text(m.showSidebar ? "Rail On" : "Rail Hidden")
                        .font(.mono(10.5, .medium))
                        .foregroundStyle(p.t2)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(p.sf.opacity(0.5)))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(p.bd, lineWidth: 0.5))
                }.buttonStyle(.plain).help("Toggle Folder Rail (⌘⌥S)")
                let snap = m.aiBudgetSnapshot
                Pill(snap.runTokens == 0 ? .good : .accent, "\(snap.runTokens) tok · \(m.modelName)")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(p.mac ? Color.clear : p.bar)
        .overlay(alignment: .bottom) { p.bd.frame(height: 0.5) }
    }
}

/// Scalable virtualized folder rail (212 pt, auto-hides on tabs 4–6, zero 4k cap).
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
            let isOpen = m.open.contains(n.path) || !f.isEmpty
            let at = out.count
            out.append(.init(id: "d" + n.path, depth: d, name: n.name, count: n.count, open: n.folders.isEmpty && n.files.isEmpty ? nil : isOpen, pick: .folder(n.path)))
            if isOpen {
                for child in n.folders { walk(child, d + 1) }
                for x in n.files where f.isEmpty || x.name.lowercased().contains(f) {
                    out.append(.init(id: "f" + x.id, depth: d + 1, name: x.name, count: nil, open: nil, pick: .file(x.id)))
                }
            }
            if !f.isEmpty, out.count == at + 1, !n.name.lowercased().contains(f) { out.removeLast() }
        }
        walk(r, 0)
        return out
    }
    var foot: String {
        guard let t = m.snap.tree else { return "" }
        if m.showProposal, let c = m.snap.chosen, let s = m.snap.measures[c] { return "\(t.files.count) files · \(s.folders) folders\n\(s.moved) moved · \(t.files.count - s.moved) stay" }
        return "\(t.files.count) files · \(t.dirs.count) folders · \(sizeText(t.totalSize))\n\(t.bundles.count) protected bundle\(t.bundles.count == 1 ? "" : "s")"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("FOLDERS").font(.mono(10.8, .semibold)).foregroundStyle(p.ac)
                Spacer()
                if m.snap.tree != nil {
                    Segments(["NOW", "PLAN"], m.showProposal ? 1 : 0) { i in
                        if i == 1, m.snap.chosen == nil {
                            m.message = ("Proposal", "There is no proposal yet. Make one on Rules & Watch → Rules, or press P.")
                        } else {
                            m.showProposal = i == 1
                            m.open.formUnion((root?.folders ?? []).prefix(5).map(\.path))
                        }
                    }
                }
            }
            if m.snap.tree == nil {
                Box { Text(m.busy == nil ? "No folder open.\n\nOpen a folder to see\nthe live tree here." : "Reading the folder…").font(.ui(12.8)).foregroundStyle(p.t2).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                Field("Filter tree", text: $m.filter, icon: true, size: 12)
                let list = rows
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(list) { r in
                            HStack(spacing: 5) {
                                Text(r.open == nil ? "" : r.open! ? "▼" : "▶").font(.system(size: 7.5)).foregroundStyle(p.ac).frame(width: 9)
                                Text(r.name).font(.ui(12.4, r.count == nil ? .regular : .semibold)).foregroundStyle(r.count == nil ? p.t2 : p.tx).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if let c = r.count { Text("\(c)").font(.mono(10.8)).foregroundStyle(p.mu) }
                            }
                            .padding(.leading, 3 + CGFloat(r.depth) * 13)
                            .padding(.trailing, 5)
                            .frame(height: 23)
                            .background(alignment: .leading) { if r.pick == m.pick { p.sel.overlay(alignment: .leading) { p.ac.frame(width: 2.5) } } }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                m.pick = r.pick
                                if case .folder(let f) = r.pick {
                                    if m.open.contains(f) { m.open.remove(f) } else { m.open.insert(f) }
                                }
                            }
                        }
                    }
                }.scrollIndicators(list.count > 22 ? .automatic : .never)
                p.bd.frame(height: 0.5)
                Text(foot).font(.mono(11)).foregroundStyle(p.t2).lineSpacing(1.5)
            }
            HStack(spacing: 6) {
                Btn("Open…", "", m.ws == nil ? .primary : .plain) { m.chooseFolder() }.disabled(!m.idle)
                Btn("Rescan", "", wide: true) { m.rescan() }.disabled(m.ws == nil || !m.idle)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(p.mac ? p.dim.opacity(0.35) : p.dim)
    }
}

/// Event-driven status bar observing ProgressHUD directly (zero 8.3 Hz AppModel tick storm).
struct StatusBar: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel
    @ObservedObject var progress: ProgressHUD
    var items: [(String, String, Color)] {
        let mem = m.stand?.memory ?? Memory.text
        let swap = m.stand?.swap ?? SwapGuard.usedMB()
        let id = m.plan?.report["identical"]["totals"]
        let extra = id?["extras"].int ?? 0
        let copies = m.showProposal ? m.settings["apply_mode"].text != "in-place" : m.copyMode || (m.plan.map { !$0.method.isEmpty && $0.method != "rules-first" } ?? false) && m.settings["apply_mode"].text != "in-place"
        let op = progress.snapshot?.summary ?? (m.ws == nil ? "waiting for a folder" : m.dry != nil ? "dry run passed" : "idle")
        return [
            ("MODEL", m.modelName, p.ac),
            ("RAM", mem, p.ac),
            ("SWAP", swap.map { "\(Int($0)) MB" } ?? "unknown", p.gn),
            ("WATCH", m.isWatching ? "\(m.watchBackend) active" : "off", m.isWatching ? p.gn : p.mu),
            ("CONFLICT", m.conflictPolicy.shortLabel, p.am),
            ("IDENT", m.plan == nil ? "–" : extra == 0 ? "none" : "\(extra) extra → \(m.identical == "trash" ? "Trash" : "_Duplicates")", p.ac),
            ("APPLY", copies ? "copy" : "in place", p.am),
            ("PENDING", "\(m.plan?.count(.pending) ?? 0)", p.am),
            ("OP", op, p.ac),
        ]
    }
    var body: some View {
        HStack(spacing: 13) {
            ForEach(items.indices, id: \.self) { i in
                let x = items[i]
                HStack(spacing: 4) {
                    Text(x.0).font(.mono(11, .bold)).foregroundStyle(x.2)
                    Text(x.1).font(.mono(11)).foregroundStyle(p.t2)
                }.lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 28)
        .background(p.mac ? Color.clear : p.bar)
        .clipped()
        .overlay(alignment: .top) { p.bd.frame(height: 0.5) }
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
