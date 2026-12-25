// The themes. Every colour in the window comes from here. System (the default) follows macOS: the new Dark when macOS is dark, the new Light when macOS is light.
import SwiftUI

public struct Palette: Equatable {
    public let id: String, name: String
    /// True for the new Dark and Light looks, which use the macOS appearance.
    var mac: Bool { id == "dark" || id == "light" }
    /// How much of the window colour lies over the blurred desktop in those two looks.
    var veil: Double { id == "light" ? 0.42 : 0.45 }
    let bg, win, bar, sf, card, dim, bd, bs, tx, t2, mu, ac, gn, am, rd, pu, cy, pri, pt, sel: Color
    init(_ id: String, _ name: String, _ h: [UInt32]) {
        self.id = id; self.name = name
        let c = h.map { Color(.sRGB, red: Double($0 >> 16) / 255, green: Double($0 >> 8 & 255) / 255, blue: Double($0 & 255) / 255) }
        bg = c[0]; win = c[1]; bar = c[2]; sf = c[3]; card = c[4]; dim = c[5]; bd = c[6]; bs = c[7]; tx = c[8]; t2 = c[9]; mu = c[10]; ac = c[11]; gn = c[12]; am = c[13]; rd = c[14]; pu = c[15]; cy = c[16]; pri = c[17]; pt = c[18]; sel = c[19]
    }
    public static let huddy = Palette("huddy", "HUDdy", [0x04080f, 0x070d16, 0x0a1420, 0x0b1523, 0x0f1c2e, 0x0b1422, 0x1e3a5f, 0x2d5a8e, 0xebf5ff, 0x9dc0e0, 0x7fa3c7, 0x38bdf8, 0x34d399, 0xfbbf24, 0xfb7185, 0xc084fc, 0x22d3ee, 0x38bdf8, 0x04121f, 0x0d2c44])
    public static let slate = Palette("huddy-slate", "HUDdy Slate", [0x080b10, 0x0d1117, 0x11161e, 0x11161e, 0x161b22, 0x12161d, 0x30363d, 0x484f58, 0xe6edf3, 0xa9b3bf, 0x8d96a1, 0x4493f8, 0x3fb950, 0xd29922, 0xf85149, 0xbc8cff, 0x56d4dd, 0x2a74d8, 0xffffff, 0x152a45])
    /// The new macOS-style looks. Window, text and accent are the approved colours.
    public static let dark = Palette("dark", "Dark", [0x1e1e1e, 0x1e1e1e, 0x1e1e1e, 0x323234, 0x2a2a2c, 0x242426, 0x3d3d40, 0x545458, 0xf5f5f7, 0xb8b8bd, 0x98989d, 0x0a84ff, 0x30d158, 0xffd60a, 0xff453a, 0xbf5af2, 0x64d2ff, 0x0a84ff, 0xffffff, 0x0a3a6b])
    public static let light = Palette("light", "Light", [0xf5f5f7, 0xf5f5f7, 0xf5f5f7, 0xf0f0f3, 0xffffff, 0xf2f2f5, 0xdcdce0, 0xc7c7cc, 0x1d1d1f, 0x515154, 0x6e6e73, 0x007aff, 0x248a3d, 0xa05a00, 0xd70015, 0x8944ab, 0x0071a4, 0x007aff, 0xffffff, 0xd9e9ff])
    /// The saved choices, in the order Settings shows them.
    public static let choices: [(id: String, name: String)] = [("system", "System (default)"), ("dark", "Dark"), ("light", "Light"), ("huddy", "HUDdy"), ("huddy-slate", "HUDdy Slate")]
    public static func choice(_ id: String) -> String { choices.contains { $0.id == id } ? id : "system" }
    /// The look a saved choice draws. System follows macOS and never resolves to HUDdy or HUDdy Slate.
    public static func resolve(_ choice: String, systemDark: Bool) -> Palette {
        switch choice { case "dark": dark; case "light": light; case "huddy": huddy; case slate.id: slate; default: systemDark ? dark : light }
    }
    /// macOS appearance as this app sees it: the per-app setting if one exists, otherwise the system setting.
    public static var systemIsDark: Bool {
        if let app = Bundle.main.bundleIdentifier, let s = UserDefaults.standard.persistentDomain(forName: app)?["AppleInterfaceStyle"] as? String { return s == "Dark" }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
    public static func named(_ id: String) -> Palette { resolve(choice(id), systemDark: systemIsDark) }
    /// Folder colours, the same in 3D, Graph and Compare.
    func tint(_ i: Int) -> Color { i < 0 ? [tx, t2, win][min(2, -i - 1)] : [ac, gn, am, pu, cy, rd, Color(.sRGB, red: 0x8f / 255, green: 0xb4 / 255, blue: 1)][i % 7] }
    func tone(_ t: Tone) -> Color { switch t { case .accent: ac; case .good: gn; case .warn: am; case .plum: pu; case .cyan: cy; case .bad: rd; case .plain: t2; case .muted: mu; case .text: tx } }
}
enum Tone { case accent, good, warn, plum, cyan, bad, plain, muted, text }

/// Whether the window is drawing a new Dark or Light look. Set before the window draws; read by the shared fonts and parts.
@MainActor enum Look { static var mac = false }

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.huddy }
extension EnvironmentValues { var pal: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } } }

extension Font {
    static func ui(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w) }
    /// Monospaced HUD chrome in HUDdy and HUDdy Slate; the system font in the new Dark and Light looks.
    static func mono(_ s: CGFloat, _ w: Font.Weight = .medium) -> Font { MainActor.assumeIsolated { Look.mac } ? .system(size: s, weight: w) : .system(size: s, weight: w, design: .monospaced) }
}

/// Native behind-window blur for the new Dark and Light looks, the same whether or not the window has the focus. HUDdy and HUDdy Slate keep their painted window.
struct Backdrop: NSViewRepresentable {
    static func blur() -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; return v }
    func makeNSView(context: Context) -> NSVisualEffectView { Self.blur() }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
/// Lets the desktop show through the window only while a macOS look is drawn.
struct WindowGlass: NSViewRepresentable {
    let mac: Bool, opaque: Color
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { tune(v) }; return v }
    func updateNSView(_ v: NSView, context: Context) { DispatchQueue.main.async { tune(v) } }
    func tune(_ v: NSView) { guard let w = v.window else { return }; w.isOpaque = !mac; w.backgroundColor = mac ? .clear : NSColor(opaque) }
}
