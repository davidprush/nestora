// The menu bar and keyboard shortcuts: Cmd+1–6 tabs, Option+1–3 sub-pills, Cmd+Option+S folder rail.
import SwiftUI

public struct NestoraCommands: Commands {
    @ObservedObject var m: AppModel
    public init(_ m: AppModel) { self.m = m }
    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open folder…") { m.chooseFolder() }.keyboardShortcut("o", modifiers: .command)
            Button("Rescan") { m.rescan() }.keyboardShortcut("r", modifiers: .command).disabled(!m.ready)
            Divider()
            Button("Open Review Sheet") { m.reviewing = true }.keyboardShortcut("v", modifiers: .command).disabled(m.plan == nil)
            Button("Toggle Folder Rail") { m.toggleSidebar() }.keyboardShortcut("s", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo last apply") { m.undo() }.keyboardShortcut("z", modifiers: .command).disabled(!m.idle || m.snap.history.first { !$0.undone } == nil)
        }
        CommandMenu("Navigate") {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                Button(t.title) { m.selectTab(t) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Divider()
            ForEach(0..<3, id: \.self) { i in
                Button("Sub-view \(i + 1)") { m.selectSubTab(i) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .option)
            }
            Divider()
            Button("Stop") { m.busy?.cancel() }.keyboardShortcut(.cancelAction).disabled(m.idle)
        }
    }
}
