import SwiftUI
import NestoraUI

// Path arguments are taken away before SwiftUI starts, because SwiftUI shows no window when it gets one.
let launchPaths = LaunchArguments.takePathArguments()

NestoraApp.main()

struct NestoraApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        Window("Nestora", id: "main") {
            RootView(model).frame(minWidth: 1240, minHeight: 760).ignoresSafeArea().onAppear { delegate.model = model; delegate.start() }
        }
        .windowStyle(.hiddenTitleBar).defaultSize(width: 1520, height: 838)
        .commands { NestoraCommands(model) }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    var model: AppModel?, waiting: String? = LaunchArguments.existingFolder(in: launchPaths), monitor: Any?
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(.regular); NSApp.activate() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    @MainActor func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard let m = model, m.working else { return .terminateNow }
        let q = NSAlert(); q.messageText = "Nestora is still working."; q.informativeText = "Let it finish or press Cancel in the window first. Quitting in the middle of an apply is repaired the next time the folder is opened."
        q.addButton(withTitle: "Keep working"); q.addButton(withTitle: "Quit anyway")
        return q.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
    func application(_ a: NSApplication, open urls: [URL]) { guard let u = urls.first(where: \.hasDirectoryPath) else { return }; Task { @MainActor in if let m = model { m.openFolder(u.path) } else { waiting = u.path } } }
    @MainActor func start() {
        if let w = waiting { waiting = nil; model?.openFolder(w) }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                let c = e.charactersIgnoringModifiers ?? "", plain = e.modifierFlags.intersection([.command, .control, .option]).isEmpty, typing = NSApp.keyWindow?.firstResponder is NSTextView
                guard plain, !typing, NSApp.keyWindow?.attachedSheet == nil, NSApp.modalWindow == nil else { return e }
                return MainActor.assumeIsolated { self?.model?.key(c, shift: e.modifierFlags.contains(.shift)) ?? false } ? nil : e
            }
        }
    }
}
