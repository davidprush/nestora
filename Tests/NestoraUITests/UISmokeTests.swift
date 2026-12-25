// Draws every view in both themes from the invented sample folder, and drives the window's own model through the six steps.
import XCTest
import SwiftUI
@testable import NestoraUI
@testable import NestoraCore

private typealias Tab = NestoraUI.Tab

@MainActor final class WindowTests: XCTestCase {
    nonisolated(unsafe) static var base = ""
    override class func setUp() {
        base = NSTemporaryDirectory() + "nestora-ui-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        setenv("XDG_CONFIG_HOME", base + "/config", 1); setenv("XDG_CACHE_HOME", base + "/cache", 1); setenv("NESTORA_INDEX", base + "/index", 1)
        setenv("PATH", "/usr/bin:/bin", 1)   // optional tools on the build machine must not show in the pictures
        _ = NSApplication.shared
    }
    override class func tearDown() { try? FileManager.default.removeItem(atPath: base) }
    func model(_ name: String = #function) throws -> AppModel {
        let dir = WindowTests.base + "/" + name.filter(\.isLetter)
        let m = AppModel(settings: Settings(path: dir + "/settings.json"))
        m.stand = ("9 of 16 GB free", 0)
        m.openFolder(try DemoTree.makeSample(dir + "/Sample Archive")); wait(m)
        XCTAssertNil(m.message.map { $0.title + ": " + $0.text })
        return m
    }
    func wait(_ m: AppModel, _ s: Double = 120) { let end = Date().addingTimeInterval(s); while !m.idle, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }; XCTAssertTrue(m.idle, "work did not finish") }
    func picture(_ m: AppModel, _ name: String, _ size: CGSize = CGSize(width: 1520, height: 838)) throws -> NSBitmapImageRep {
        let v = NSHostingView(rootView: RootView(m, lights: true).frame(width: size.width, height: size.height))
        let win = NSWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v; v.frame.size = size; v.layoutSubtreeIfNeeded()
        for _ in 0..<4 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)); v.layoutSubtreeIfNeeded() }
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 1.5), pixelsHigh: Int(size.height * 1.5), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        r.size = size; v.cacheDisplay(in: v.bounds, to: r)
        if let out = ProcessInfo.processInfo.environment["NESTORA_RENDERS"] { try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png")) }
        win.orderOut(nil)
        return r
    }
    /// A picture counts only when every side of the window has something drawn on it.
    func drawn(_ r: NSBitmapImageRep, _ name: String) {
        for (i, box) in [(0.2, 0.2, 0.6, 0.9), (0.6, 0.2, 1.0, 0.9), (0.0, 0.0, 1.0, 0.12), (0.0, 0.95, 1.0, 1.0)].enumerated() {
            var seen = Set<Int>()
            for y in stride(from: Int(box.1 * Double(r.pixelsHigh)), to: Int(box.3 * Double(r.pixelsHigh)), by: 5) { for x in stride(from: Int(box.0 * Double(r.pixelsWide)), to: Int(box.2 * Double(r.pixelsWide)), by: 5) { if let c = r.colorAt(x: x, y: y) { seen.insert(Int(c.redComponent * 31) << 10 | Int(c.greenComponent * 31) << 5 | Int(c.blueComponent * 31)) } } }
            XCTAssertGreaterThan(seen.count, 6, "\(name) region \(i) looks empty")
        }
    }
    func some(_ m: AppModel) throws { // a half-finished review, as in the prototype
        let p = m.plan!
        for (i, x) in p.items.enumerated() where i % 3 != 0 { try p.set(x.id, i % 11 == 7 ? .rejected : .accepted) }
        m.touch()
    }
    func testTabOrder() { XCTAssertEqual(Tab.allCases.map(\.rawValue), ["ACTIONS", "3D", "GRAPH", "DETAILS", "COMPARE", "DRY RUN", "STRATEGIES", "INSIGHTS", "SEARCH", "LOG", "CHECKS", "NAMING", "DEEP SCAN", "SETTINGS"]) }
    func testAllViewsInBothThemes() throws {
        let m = try model()
        XCTAssertEqual(m.tab, .actions, "a finished scan lands on Actions")
        XCTAssertEqual(m.snap.tree?.files.count, 248)
        try some(m)
        m.rank(model: false); wait(m); m.generate(); wait(m)
        m.showProposal = false; m.open = ["", "Documents", "Photos", "Projects"]
        try Partition.rebuild(m.ws!.root, by: "both", maxFiles: 50).save(); m.refresh()
        let ids = m.snap.tree!.files
        try m.ws!.tag(ids.filter { $0.rel.contains("Invoice Roof") || $0.rel.contains("Boiler") }.map(\.id), "household"); try m.ws!.tag(ids.filter { $0.rel.contains("Kiln") }.map(\.id), "kiln"); try m.ws!.tag(ids.filter { $0.rel.contains("Garden") }.map(\.id), "garden"); try m.ws!.tag([ids[3].id, ids[40].id], "todo")
        m.exampleRules(); m.refresh(); XCTAssertNil(m.message.map { $0.text })
        let keep = m.plan!.items.map(\.status)
        for theme in [Palette.huddy, .slate] {
            m.palette = theme
            let pre = theme == .slate ? "slate-" : "", all: [(String, Tab)] = [("01-actions", .actions), ("03-3d", .space), ("04-graph", .graph), ("05-details", .details), ("06-compare", .compare), ("08-strategies", .strategies), ("09-insights", .insights), ("10-search", .search), ("11-log", .log), ("12-checks", .checks), ("13-naming", .naming), ("14-deep-scan", .deep), ("15-settings", .settings)]
            m.dry = nil; m.dryHash = ""; for (i, x) in keep.enumerated() { try m.plan!.set(m.plan!.items[i].id, x) }; m.touch()
            for (n, t) in all {
                m.tab = t
                m.pick = t == .details ? .file(ids.first { $0.name == "scan0001.pdf" }!.id) : t == .space ? .folder("Projects") : .none
                m.showProposal = [.space, .graph, .compare].contains(t); m.graphShows = m.snap.chosen!
                if t == .search { m.query = "invoice ext:pdf after:2024-01-01 -draft"; m.search(); XCTAssertGreaterThan(m.hits.count, 5); m.pick = .file(m.hits[2].id) }
                drawn(try picture(m, pre + n), n)
            }
            m.tab = .actions; m.pick = .none; m.review(); drawn(try picture(m, pre + "02-review-sheet"), "review"); m.reviewing = false
            m.resetAll(); m.acceptAll(); m.finalise(); wait(m); m.dryRun(); wait(m); XCTAssertNotNil(m.dry); XCTAssertEqual(m.tab, .dryRun)
            drawn(try picture(m, pre + "07-dry-run"), "dry run")
            let f = AppModel(settings: Settings(path: WindowTests.base + "/first/\(theme.id).json")); f.palette = theme; f.stand = m.stand
            f.settings.set("recent_folders", [["path": "/Sample/Sample Archive", "note": "248 files · 12 pending", "when": "2026-01-12"], ["path": "/Sample/Workshop Notes", "note": "1106 files · part 5 of 9", "when": "2026-01-09"], ["path": "/Sample/Family Scans", "note": "412 files · tidy", "when": "2026-01-03"]])
            f.settings.set("sessions", [["path": "/Sample/PARA comparison.nestora.json", "when": "2026-01-08"], ["path": "/Sample/Before the clean-up.nestora.json", "when": "2026-01-02"]])
            drawn(try picture(f, pre + "16-first-open"), "first open")
        }
    }
    func testSmallestWindowStillDraws() throws {
        let m = try model(); m.rank(model: false); wait(m); m.generate(); wait(m); XCTAssertEqual(m.snap.proposals.count, 4, "Compare is shown with proposals in it")
        for t in Tab.allCases { m.tab = t; m.showProposal = [.space, .graph, .compare].contains(t); m.graphShows = m.showProposal ? m.snap.chosen! : "current"; drawn(try picture(m, "small-\(t.rawValue)", CGSize(width: 1240, height: 760)), t.rawValue) }
    }
}
