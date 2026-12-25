// A table that fills its card. A short list spreads out; a long one scrolls inside the card, never the window.
import SwiftUI

struct Col { let title: String, width: CGFloat?, right: Bool; init(_ t: String, _ w: CGFloat? = nil, right: Bool = false) { title = t; width = w; self.right = right } }
struct Cell {
    let view: AnyView
    init<V: View>(@ViewBuilder _ v: () -> V) { view = AnyView(v()) }
    init(_ s: String, _ tone: Tone = .text, plain: Bool = false) { view = AnyView(CellText(s: s, tone: tone, plain: plain)) }
}
private struct CellText: View { @Environment(\.pal) private var p; let s: String, tone: Tone, plain: Bool; var body: some View { Text(s).font(plain ? .ui(13.2, .medium) : .mono(12.6)).foregroundStyle(p.tone(tone)).lineLimit(1).truncationMode(.middle).help(s) } }

struct Table: View {
    @Environment(\.pal) private var p
    let cols: [Col], count: Int, chosen: Int?, minRow: CGFloat, maxRow: CGFloat, pick: ((Int) -> Void)?, cells: (Int) -> [Cell]
    init(_ cols: [Col], count: Int, chosen: Int? = nil, minRow: CGFloat = 27, maxRow: CGFloat = 46, pick: ((Int) -> Void)? = nil, cells: @escaping (Int) -> [Cell]) { self.cols = cols; self.count = count; self.chosen = chosen; self.minRow = minRow; self.maxRow = maxRow; self.pick = pick; self.cells = cells }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(cols.indices, id: \.self) { c in slot(c) { Text(cols[c].title).font(.mono(11.5, .semibold)).foregroundStyle(p.mu).lineLimit(1) } } }.frame(height: 27)
            p.bs.frame(height: 1)
            GeometryReader { g in
                let h = max(minRow, min(maxRow, g.size.height / CGFloat(max(1, count))))
                ScrollViewReader { r in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<count, id: \.self) { i in
                                let row = cells(i)
                                HStack(spacing: 0) { ForEach(cols.indices, id: \.self) { c in slot(c) { if c < row.count { row[c].view } } } }
                                    .frame(height: h).background(i == chosen ? p.sel : .clear).overlay(alignment: .leading) { if i == chosen { p.ac.frame(width: 3) } }
                                    .overlay(alignment: .bottom) { if i < count - 1 { p.bd.opacity(0.55).frame(height: 1) } }.contentShape(Rectangle()).onTapGesture { pick?(i) }.id(i)
                            }
                        }
                    }.scrollIndicators(CGFloat(count) * minRow > g.size.height ? .automatic : .never).onChange(of: chosen) { _, n in if let n { r.scrollTo(n) } }
                }
            }
        }
    }
    @ViewBuilder private func slot<V: View>(_ c: Int, @ViewBuilder _ v: () -> V) -> some View {
        let a: Alignment = cols[c].right ? .trailing : .leading
        if let w = cols[c].width { v().padding(.horizontal, 8).frame(width: w, alignment: a).clipped() } else { v().padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: a).clipped() }
    }
}
/// Lines that share the card when they fit and scroll inside it when they do not.
struct Lines<C: View>: View {
    let count: Int, minRow: CGFloat, maxRow: CGFloat
    @ViewBuilder var line: (Int) -> C
    init(_ count: Int, minRow: CGFloat = 28, maxRow: CGFloat = 56, @ViewBuilder line: @escaping (Int) -> C) { self.count = count; self.minRow = minRow; self.maxRow = maxRow; self.line = line }
    var body: some View {
        GeometryReader { g in
            let h = max(minRow, min(maxRow, g.size.height / CGFloat(max(1, count))))
            ScrollView(.vertical) { LazyVStack(spacing: 0) { ForEach(0..<count, id: \.self) { i in line(i).frame(height: h) } } }.scrollIndicators(CGFloat(count) * minRow > g.size.height ? .automatic : .never)
        }
    }
}
