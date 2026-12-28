// The window's own steps, in the order a person takes them. Nothing here opens a panel.
import XCTest
import SwiftUI
@testable import NestoraUI
@testable import NestoraCore

@MainActor final class FlowTests: XCTestCase {
    var base = ""
    override func setUp() async throws {
        base = FS.resolve(NSTemporaryDirectory()) + "/nestora-flow-" + UUID().uuidString.prefix(8); try FS.mkdirs(base)
        setenv("XDG_CONFIG_HOME", base + "/config", 1); setenv("XDG_CACHE_HOME", base + "/cache", 1); setenv("PATH", "/usr/bin:/bin", 1); unsetenv("NESTORA_INDEX")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(atPath: base) }
    func wait(_ m: AppModel) { let end = Date().addingTimeInterval(60); while !m.idle, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }; XCTAssertTrue(m.idle) }
    func open() throws -> (AppModel, String) { let r = try DemoTree.makeSample(base + "/Sample Archive"), m = AppModel(settings: Settings(path: base + "/settings.json")); m.openFolder(r); wait(m); XCTAssertNil(m.message?.text); return (m, r) }

    func testSixStepsThenUndo() throws {
        let (m, root) = try open(), before = Doctor.treeHash(root)
        XCTAssertEqual(m.tab, .organize); XCTAssertEqual(m.currentSubTab, 0); XCTAssertEqual(m.plan?.items.count, 19)
        m.apply(); XCTAssertEqual(m.message?.title, "Apply", "apply needs a dry run"); m.message = nil; XCTAssertEqual(Doctor.treeHash(root), before)
        m.dryRun(); XCTAssertEqual(m.message?.title, "Dry run", "a dry run needs a hash"); m.message = nil
        XCTAssertTrue(m.key("v", shift: false)); XCTAssertTrue(m.reviewing); XCTAssertTrue(m.key("a", shift: true)); XCTAssertEqual(m.plan?.count(.accepted), 19)
        XCTAssertTrue(m.key("h", shift: false)); XCTAssertFalse(m.reviewing); m.dryRun(); wait(m); XCTAssertEqual(m.tab, .organize); XCTAssertEqual(m.currentSubTab, 2); XCTAssertFalse(m.copyMode, "tidy changes the folder in place")
        XCTAssertEqual(Doctor.treeHash(root), before)
        m.apply(); wait(m); XCTAssertEqual(m.message?.title, "Applied"); m.message = nil; XCTAssertNotEqual(Doctor.treeHash(root), before); XCTAssertEqual(m.plan?.items.count, 0, "nothing left to tidy")
        m.askUndo(nil); XCTAssertNotNil(m.form); m.form = nil; m.undo(); wait(m); XCTAssertNil(m.message?.text); XCTAssertEqual(Doctor.treeHash(root), before)
    }
    func testChangingADecisionNeedsANewDryRun() throws {
        let (m, root) = try open(), before = Doctor.treeHash(root)
        m.acceptAll(); m.finalise(); m.dryRun(); wait(m); XCTAssertNotNil(m.dry)
        m.review(); m.row = 0; m.decide(.rejected); XCTAssertNil(m.dry); m.reviewing = false
        m.apply(); wait(m); XCTAssertEqual(m.message?.title, "Apply"); XCTAssertEqual(Doctor.treeHash(root), before)
    }
    func testProposalsDefaultToASeparateCopy() throws {
        let (m, root) = try open(), before = Doctor.treeHash(root)
        m.generate(); wait(m); XCTAssertEqual(m.snap.proposals.count, 4); XCTAssertEqual(m.snap.proposals.map(\.groupedBy), ["rules", "hybrid", "tfidf", "date"], "each row names its own algorithm"); m.reviewProposal(); wait(m); m.acceptAll(); m.finalise(); m.dryRun(); wait(m)
        XCTAssertTrue(m.copyMode); XCTAssertEqual(Doctor.treeHash(root), before)
    }
    func testThemeAndRankAreKept() throws {
        let (m, _) = try open(); m.setTheme(.slate); m.rank(model: false); wait(m); XCTAssertEqual(m.snap.strategies.count, 13); m.settings.save()
        XCTAssertEqual(AppModel(settings: Settings(path: m.settings.path)).palette.id, Palette.slate.id)
    }
    func testRankWithoutAServerExplains() throws {
        let (m, _) = try open(); m.settings.set("llm.rules_only", false); m.settings.set("llm.ollama_url", "http://127.0.0.1:9"); m.settings.set("llm.lmstudio_url", "http://127.0.0.1:9")
        m.rank(model: true); wait(m); XCTAssertTrue(m.message?.text.contains("No local model server") ?? false); XCTAssertEqual(m.snap.strategies.count, 13)
    }
    func testWindowNeverOffersPermanentDeletion() throws {
        let (m, _) = try open(); m.tidy { $0.identical = "trash" }; wait(m)
        XCTAssertFalse(m.plan!.items.contains { $0.action == "delete" }); XCTAssertNotEqual(m.settings["tidy.identical"].text, "delete")
    }
    func testDeepScanAndPartsFromTheWindow() throws {
        let (m, root) = try open(), before = Doctor.treeHash(root)
        m.deepScan(); wait(m); XCTAssertNil(m.message?.text); XCTAssertGreaterThan(m.plan?.items.count ?? 0, 100)
        m.makeParts(); let form = try XCTUnwrap(m.form); m.form = nil; try form.action(["both", "50"]); wait(m); XCTAssertEqual(m.snap.parts?.parts.first?.id, "dupes"); XCTAssertEqual(m.snap.parts?.parts.last?.id, "final"); m.message = nil
        m.nextPart(); wait(m); XCTAssertNil(m.message?.text); XCTAssertEqual(Doctor.treeHash(root), before)
    }
}
