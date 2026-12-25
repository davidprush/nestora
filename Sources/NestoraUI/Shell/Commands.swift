// The menu bar.
import SwiftUI
import NestoraCore

public struct NestoraCommands: Commands {
    @ObservedObject var m: AppModel
    public init(_ m: AppModel) { self.m = m }
    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { m.chooseFolder() }.keyboardShortcut("o").disabled(!m.idle)
            Button("Try the Sample Folder") { m.trySample() }.disabled(!m.idle)
            Divider()
            Button("Load Session…") { m.openSession() }.disabled(!m.idle)
            Button("Save Session…") { m.saveSession() }.keyboardShortcut("s").disabled(!m.ready)
        }
        CommandGroup(replacing: .appSettings) { Button("Settings…") { m.tab = .settings }.keyboardShortcut(",") }
        CommandMenu("Folder") {
            Button("Rescan") { m.rescan() }.keyboardShortcut("r").disabled(m.ws == nil || !m.idle)
            Button("Review Changes") { m.review() }.disabled(m.plan?.items.isEmpty ?? true)
            Button("Generate Proposals") { m.generate() }.disabled(!m.ready)
            Divider()
            Button("Undo Latest Change…") { m.askUndo(nil) }.disabled(!m.ready)
        }
        CommandMenu("Go") { ForEach(Array(Tab.allCases.enumerated()), id: \.offset) { i, t in if i < 9 { Button(t.rawValue.capitalized) { m.tab = t }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) } else { Button(t.rawValue.capitalized) { m.tab = t } } } }
        CommandGroup(replacing: .help) { Button("Search Words") { m.tab = .search }; Button("Check This Mac") { m.doctor() } }
    }
}
extension AppModel { public var working: Bool { busy != nil } }
