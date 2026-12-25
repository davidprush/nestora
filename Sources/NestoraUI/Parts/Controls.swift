// Buttons, pills, switches and the other small parts.
import SwiftUI

struct Btn: View {
    enum Kind { case plain, primary, good, bad, warn, focus }
    @Environment(\.pal) private var p
    @Environment(\.isEnabled) private var on
    let title: String, key: String, want: Kind, wide: Bool, action: () -> Void
    private var kind: Kind { on ? want : .plain }   // a button that cannot be used never looks like the next step
    init(_ title: String, _ key: String = "", _ kind: Kind = .plain, wide: Bool = false, action: @escaping () -> Void) { self.title = title; self.key = key; want = kind; self.wide = wide; self.action = action }
    var body: some View {
        let edge = switch kind { case .plain: p.bs; case .primary: p.pri; case .good: p.gn; case .bad: p.rd; case .warn: p.am; case .focus: p.ac }
        let ink = switch kind { case .plain, .focus: p.tx; case .primary: p.pt; case .good: p.gn; case .bad: p.rd; case .warn: p.am }
        Button(action: action) {
            Text(key.isEmpty ? title : title + "  " + key).font(.ui(13, .semibold)).foregroundStyle(ink).lineLimit(1).fixedSize(horizontal: !wide, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 5.5).frame(maxWidth: wide ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: 6).fill(kind == .primary ? p.pri : p.mac ? p.sf.opacity(0.75) : p.sf)).overlay { if !p.mac || kind == .focus { RoundedRectangle(cornerRadius: 6).strokeBorder(edge, lineWidth: p.mac ? 0.5 : 1.3) } }
                .overlay { if kind == .focus { RoundedRectangle(cornerRadius: 8).stroke(p.ac.opacity(0.35), lineWidth: 3).padding(-2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(on ? 1 : 0.55).accessibilityLabel(title)
    }
}
struct Pill: View {
    @Environment(\.pal) private var p
    let tone: Tone, text: String
    init(_ tone: Tone, _ text: String) { self.tone = tone; self.text = text }
    var body: some View {
        let c = p.tone(tone)
        Text(text).font(.mono(11.5, .semibold)).foregroundStyle(c).lineLimit(1).fixedSize().padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(c.opacity(p.mac ? 0.14 : 0.11))).overlay { if !p.mac { Capsule().strokeBorder(c.opacity(0.55), lineWidth: 1.3) } }
    }
}
struct Dot: View { @Environment(\.pal) private var p; let tone: Tone; init(_ t: Tone) { tone = t }; var body: some View { Circle().fill(p.tone(tone)).frame(width: 8, height: 8) } }
struct Note: View { // small monospaced text
    @Environment(\.pal) private var p
    let text: String, tone: Tone
    init(_ t: String, _ tone: Tone = .plain) { text = t; self.tone = tone }
    var body: some View { Text(text).font(.mono(12)).foregroundStyle(p.tone(tone)).lineLimit(1) }
}
struct Para: View { // explanatory text
    @Environment(\.pal) private var p
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.ui(13)).foregroundStyle(p.t2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
}
struct Bar: View {
    @Environment(\.pal) private var p
    let part: Double, color: Color?
    init(_ part: Double, _ color: Color? = nil) { self.part = part; self.color = color }
    var body: some View { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(p.bs.opacity(0.45)); Capsule().fill(color ?? p.ac).frame(width: max(0, min(1, part.isFinite ? part : 0)) * g.size.width) } }.frame(height: 7) }
}
struct Segments: View {
    @Environment(\.pal) private var p
    @Environment(\.isEnabled) private var on
    let items: [String], chosen: Int, pick: (Int) -> Void
    init(_ items: [String], _ chosen: Int, pick: @escaping (Int) -> Void) { self.items = items; self.chosen = chosen; self.pick = pick }
    var body: some View { ViewThatFits(in: .horizontal) { row(12, 9); row(11, 6); row(10, 4) }.opacity(on ? 1 : 0.5) }
    @ViewBuilder func row(_ size: CGFloat, _ pad: CGFloat) -> some View {
        if p.mac {
            HStack(spacing: 2) {
                ForEach(items.indices, id: \.self) { i in
                    Button { pick(i) } label: {
                        Text(items[i].macWords).font(.ui(size, i == chosen ? .semibold : .regular)).foregroundStyle(i == chosen ? p.tx : p.t2).lineLimit(1).fixedSize().padding(.horizontal, pad).padding(.vertical, 4)
                            .background { if i == chosen { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.id == "light" ? Color.white : p.bs.opacity(0.7)).shadow(color: .black.opacity(0.18), radius: 1, y: 0.5) } }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(i == chosen ? .isSelected : [])
                }
            }.padding(2).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.sf.opacity(0.7)))
        } else {
        HStack(spacing: -1) {
            ForEach(items.indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Text(items[i]).font(.mono(size, .semibold)).foregroundStyle(i == chosen ? p.ac : p.t2).lineLimit(1).fixedSize().padding(.horizontal, pad).padding(.vertical, 5)
                        .background(i == chosen ? p.sel : .clear).overlay(Rectangle().strokeBorder(i == chosen ? p.ac : p.bs, lineWidth: 1)).contentShape(Rectangle())
                }.buttonStyle(.plain).zIndex(i == chosen ? 1 : 0).accessibilityAddTraits(i == chosen ? .isSelected : [])
            }
        }
        }
    }
}
/// One line of a card. Lines share the height of the card.
struct Line<Lead: View, End: View>: View {
    @Environment(\.pal) private var p
    var last = false, lit = false
    @ViewBuilder var lead: Lead
    @ViewBuilder var end: End
    init(last: Bool = false, lit: Bool = false, @ViewBuilder _ lead: () -> Lead, @ViewBuilder end: () -> End) { self.last = last; self.lit = lit; self.lead = lead(); self.end = end() }
    var body: some View {
        HStack(spacing: 10) { lead.font(.ui(13.6)).foregroundStyle(p.tx).lineLimit(1); Spacer(minLength: 0); end }
            .padding(.horizontal, lit ? 8 : 0).frame(maxWidth: .infinity, maxHeight: .infinity).frame(minHeight: 20)
            .background(alignment: .leading) { if lit { p.sel.overlay(alignment: .leading) { p.ac.frame(width: 3) } } }
            .overlay(alignment: .bottom) { if !last { p.bd.opacity(0.55).frame(height: 1) } }.contentShape(Rectangle())
    }
}
extension Line where Lead == Text, End == Note {
    init(_ a: String, _ b: String = "", tone: Tone = .plain, last: Bool = false, lit: Bool = false) { self.init(last: last, lit: lit, { Text(a) }, end: { Note(b, tone) }) }
}
struct DotLine: View {
    let tone: Tone, text: String, note: String
    init(_ tone: Tone, _ text: String, _ note: String = "") { self.tone = tone; self.text = text; self.note = note }
    var body: some View { Line { HStack(spacing: 10) { Dot(tone); Text(text) } } end: { Note(note) } }
}
struct Mark: View {
    @Environment(\.pal) private var p
    let on: Bool, round: Bool
    var body: some View {
        if p.mac && !round {   // a macOS tick box
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(on ? p.ac : p.sf.opacity(0.6)).overlay { if !on { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(p.bs.opacity(0.8), lineWidth: 1) } }
                .overlay { if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }.frame(width: 15, height: 15)
        } else if round && p.mac {
            Circle().strokeBorder(p.ac, lineWidth: 1.4).overlay { if on { Circle().fill(p.ac).padding(3.4) } }.frame(width: 14, height: 14)
        } else if round { Circle().strokeBorder(p.ac, lineWidth: 1.4).overlay { if on { Circle().fill(p.ac).padding(3.4) } }.frame(width: 13, height: 13) }
        else { Rectangle().strokeBorder(p.ac, lineWidth: 1.4).overlay { if on { Rectangle().fill(p.ac).padding(3) } }.frame(width: 13, height: 13) }
    }
}
/// A tick box or radio line.
struct Choice: View {
    @Environment(\.pal) private var p
    @Environment(\.isEnabled) private var enabled
    let text: String, on: Bool, note: String, round: Bool, tone: Tone, action: () -> Void
    init(_ text: String, _ on: Bool, _ note: String = "", round: Bool = false, tone: Tone = .plain, action: @escaping () -> Void) { self.text = text; self.on = on; self.note = note; self.round = round; self.tone = tone; self.action = action }
    var body: some View {
        Button(action: action) { Line { HStack(spacing: 10) { Mark(on: on, round: round); Text(text) } } end: { Note(note, tone) } }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.55).accessibilityLabel(text).accessibilityValue(on ? "on" : "off").accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct Tile: View {
    @Environment(\.pal) private var p
    let name: String, value: String, tone: Tone
    var body: some View {
        VStack(alignment: .leading, spacing: 1) { Text(name).font(.mono(11.5, .semibold)).foregroundStyle(p.mu).lineLimit(1).minimumScaleFactor(0.8); Text(value).font(.mono(21, .semibold)).foregroundStyle(p.tone(tone)).lineLimit(1) }
            .padding(.horizontal, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(p.sf).overlay(Rectangle().strokeBorder(p.bd, lineWidth: 1))
    }
}
struct Field: View {
    @Environment(\.pal) private var p
    let hint: String, icon: Bool, focus: Bool
    @Binding var text: String
    var size: CGFloat = 13, submit: () -> Void = {}
    init(_ hint: String, text: Binding<String>, icon: Bool = false, focus: Bool = false, size: CGFloat = 13, submit: @escaping () -> Void = {}) { self.hint = hint; _text = text; self.icon = icon; self.focus = focus; self.size = size; self.submit = submit }
    var body: some View {
        HStack(spacing: 7) {
            if icon { Image(systemName: "magnifyingglass").font(.system(size: size - 1.5, weight: .semibold)).foregroundStyle(p.t2) }
            TextField("", text: $text, prompt: Text(hint).foregroundStyle(p.mu)).textFieldStyle(.plain).font(.mono(size)).foregroundStyle(p.tx).onSubmit(submit).accessibilityLabel(hint)
        }.padding(.horizontal, 10).padding(.vertical, 5.5).background(RoundedRectangle(cornerRadius: p.mac ? 6 : 5).fill(p.mac ? p.sf.opacity(0.7) : p.sf)).overlay(RoundedRectangle(cornerRadius: p.mac ? 6 : 5).strokeBorder(focus ? p.ac : p.mac ? p.bd.opacity(0.6) : p.bs, lineWidth: p.mac ? 0.5 : 1.2))
    }
}
struct Box<C: View>: View { @Environment(\.pal) private var p; @ViewBuilder var content: C; var body: some View { content.padding(.horizontal, 11).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: p.mac ? 6 : 5).fill(p.mac ? p.sf.opacity(0.7) : p.sf)).overlay(RoundedRectangle(cornerRadius: p.mac ? 6 : 5).strokeBorder(p.bd, lineWidth: p.mac ? 0.5 : 1)) } }
struct Pairs: View { // label and value lines
    let items: [(String, AnyView)]
    init(_ i: [(String, AnyView)]) { items = i }
    init(_ i: [(String, String)]) { items = i.map { ($0.0, AnyView(Text($0.1).textSelection(.enabled))) } }
    var body: some View { VStack(spacing: 0) { ForEach(items.indices, id: \.self) { i in Line(last: i == items.count - 1) { HStack(spacing: 10) { Note(items[i].0).frame(width: 112, alignment: .leading); items[i].1 } } end: { EmptyView() } } } }
}
/// Shown inside a card that has nothing to list yet.
struct Empty: View {
    @Environment(\.pal) private var p
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.ui(13.5)).foregroundStyle(p.t2).multilineTextAlignment(.center).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity) }
}
struct Bars: View { // named horizontal bars
    @Environment(\.pal) private var p
    let items: [(name: String, value: Int, note: String)], colors: [Int]
    var label: CGFloat = 108, end: CGFloat = 32, pick: ((Int) -> Void)?
    var body: some View {
        let most = Double(max(1, items.map(\.value).max() ?? 1))
        VStack(spacing: 0) { ForEach(items.indices, id: \.self) { i in
            HStack(spacing: 10) { Text(items[i].name).font(.ui(13)).foregroundStyle(p.tx).lineLimit(1).frame(width: label, alignment: .leading); Bar(Double(items[i].value) / most, p.tint(colors[i % colors.count])); Note(items[i].note).frame(width: end, alignment: .trailing) }
                .frame(maxHeight: .infinity).contentShape(Rectangle()).onTapGesture { pick?(i) }
        } }
    }
}

extension String {
    /// Segment labels such as CURRENT are shown as words, Current, in the new Dark and Light looks.
    var macWords: String { self == self.uppercased() && contains(where: \.isLetter) ? prefix(1) + dropFirst().lowercased() : self }
}
