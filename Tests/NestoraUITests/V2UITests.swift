// Nestora 2.0.0 UI tests: 6-tab Cmd+1..6 & Option+1..3 navigation, >4k virtualized sidebar, throttled ProgressHUD.
import XCTest
@testable import NestoraUI
@testable import NestoraCore

@MainActor final class V2UITests: XCTestCase {
    private var base = ""

    override func setUp() {
        base = NSTemporaryDirectory() + "nestora-v2-ui-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    func testSixTabsSubPillsAndAutoHidingSidebar() {
        let m = AppModel(settings: Settings(path: base + "/settings.json"))
        XCTAssertEqual(Tab.allCases.count, 6)
        XCTAssertEqual(Tab.allCases.map(\.title), ["Organize", "Explore", "Dedupe & Clean", "Rules & Watch", "AI & Budgets", "System"])
        XCTAssertEqual(m.tab, .organize)
        XCTAssertTrue(m.showSidebar)

        m.selectTab(.rules)
        XCTAssertFalse(m.showSidebar, "Folder rail auto-hides on Rules & Watch")
        m.toggleSidebar()
        XCTAssertTrue(m.showSidebar, "Cmd+Option+S overrides auto-hide")

        m.selectSubTab(2)
        XCTAssertEqual(m.currentSubTab, 2)
        m.selectTab(.ai, sub: 1)
        XCTAssertEqual(m.tab, .ai)
        XCTAssertEqual(m.currentSubTab, 1)
    }

    func testSidebarScalesBeyond4000Items() {
        let m = AppModel(settings: Settings(path: base + "/settings.json"))
        var files: [FileNode] = []
        files.reserveCapacity(4500)
        for i in 0..<4500 {
            files.append(FileNode(id: "f\(i)", rel: "item_\(i).txt", name: "item_\(i).txt", ext: "txt", size: 12, mtime: "2026-12-01", mtimeNs: 0))
        }
        let tree = Tree(root: base, files: files, dirs: [])
        m.snap.tree = tree
        m.snap.current = FolderNode.current(tree)
        m.open = [""]
        let sidebar = Sidebar(m: m)
        XCTAssertEqual(sidebar.rows.count, 4501, "Sidebar must not cap at 4,000 rows")
    }

    func testProgressHUDIsThrottledNotPollingAt8Hz() {
        let op = Operation("scan")
        op.minEmitInterval = 0.20
        var emits = 0
        op.onProgress = { _ in emits += 1 }
        op.begin("Walking", 1000)
        for i in 0..<500 { op.step("file_\(i).txt") }
        XCTAssertLessThan(emits, 10, "Throttled progress callback must coalesce rapid steps")
    }
}
