// The card every tab is built from, with the HUD corner marks.
import SwiftUI

struct Corners: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for (x, sx) in [(r.minX, 1.0), (r.maxX, -1.0)] { for (y, sy) in [(r.minY, 1.0), (r.maxY, -1.0)] {
            p.addRect(CGRect(x: min(x, x + 14 * sx), y: min(y, y + 2 * sy), width: 14, height: 2))
            p.addRect(CGRect(x: min(x, x + 2 * sx), y: min(y, y + 14 * sy), width: 2, height: 14))
        } }
        return p
    }
}
struct Panel<Extra: View, Content: View>: View {
    @Environment(\.pal) private var p
    let title: String, note: String
    var chosen = false, inset = true
    @ViewBuilder var extra: Extra
    @ViewBuilder var content: Content
    init(_ title: String, _ note: String = "", chosen: Bool = false, inset: Bool = true, @ViewBuilder extra: () -> Extra, @ViewBuilder content: () -> Content) {
        self.title = title; self.note = note; self.chosen = chosen; self.inset = inset; self.extra = extra(); self.content = content()
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if p.mac { Circle().fill(p.ac).frame(width: 7, height: 7) } else { Rectangle().fill(p.cy).frame(width: 7, height: 7) }
                Text(title).font(.mono(13, .semibold)).foregroundStyle(p.tx).fixedSize()
                Text(note).font(.mono(12)).foregroundStyle(p.t2).lineLimit(1)
                Spacer(minLength: 0)
                extra
            }
            .padding(.horizontal, 12).frame(height: 35)
            p.bd.opacity(p.mac ? 0.7 : 1).frame(height: p.mac ? 0.5 : 1)
            content.padding(.horizontal, inset ? 12 : 0).padding(.vertical, inset ? 9 : 0).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
        }
        .background(p.mac ? p.card.opacity(p.id == "light" ? 0.6 : 0.5) : p.card)
        .overlay(RoundedRectangle(cornerRadius: p.mac ? 10 : 4, style: .continuous).strokeBorder(chosen ? p.ac : p.mac ? p.bd.opacity(0.7) : p.bd, lineWidth: p.mac && !chosen ? 0.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: p.mac ? 10 : 4, style: .continuous))
        .overlay { if !p.mac { Corners().fill(p.ac).allowsHitTesting(false) } }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}
extension Panel where Extra == EmptyView {
    init(_ title: String, _ note: String = "", chosen: Bool = false, inset: Bool = true, @ViewBuilder content: () -> Content) { self.init(title, note, chosen: chosen, inset: inset, extra: { EmptyView() }, content: content) }
}
