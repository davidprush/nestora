// The promises about files: nothing moves without approval, nothing is overwritten, everything can be put back.
import XCTest
@testable import NestoraCore

class TreeCase: XCTestCase {
    nonisolated(unsafe) static var home = ""
    var root = ""
    override class func setUp() {
        home = FS.resolve(NSTemporaryDirectory()) + "/nestora-tests-" + UUID().uuidString.prefix(8)
        try? FS.mkdirs(home)
        setenv("XDG_CONFIG_HOME", home + "/config", 1); setenv("XDG_CACHE_HOME", home + "/cache", 1); setenv("NESTORA_TRASH_DIR", home + "/trash", 1); setenv("PATH", "/usr/bin:/bin", 1)
        for k in ["NESTORA_INDEX", "NESTORA_SWAP_SIM", "OLLAMA_HOST"] { unsetenv(k) }
        try? FS.mkdirs(home + "/trash")
    }
    override class func tearDown() { try? FileManager.default.removeItem(atPath: home) }
    override func setUpWithError() throws { root = "\(TreeCase.home)/t-\(UUID().uuidString.prefix(8))/Sample Archive"; try FS.mkdirs(root) }
    var settings: Settings { Settings(path: root.parentRel + "/settings.json") }
    func put(_ rel: String, _ text: String) throws { try FS.mkdirs((root + "/" + rel).parentRel); try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/" + rel)) }
    func sample() throws -> Workspace { try DemoTree.makeSample(root); let w = try Workspace(root, settings: settings); try w.scan(); try w.tidy(); return w }
    func hash() -> String { Doctor.treeHash(root) }
    /// Every file below a folder with its content hash; Nestora's own folder is left out.
    func contents(_ at: String? = nil) -> [String: String] {
        var o: [String: String] = [:]
        let r = at ?? root
        for case let f as String in FileManager.default.enumerator(atPath: r)! where !f.hasPrefix(stateDir) && FS.isFile(r + "/" + f) { o[f] = Hash.sha256(FileManager.default.contents(atPath: r + "/" + f)!) }
        return o
    }
    func accept(_ w: Workspace) throws -> String { w.plan!.acceptAll(); return try w.plan!.finalize() }
    func refuses(_ why: String, _ kinds: [NestoraError.Kind] = [], _ f: () throws -> Void, line: UInt = #line) {
        do { try f(); XCTFail("should refuse: \(why)", line: line) } catch let e as NestoraError { if !kinds.isEmpty { XCTAssertTrue(kinds.contains(e.kind), "\(why): \(e.kind) \(e.message)", line: line) } } catch { XCTFail("\(why): \(error)", line: line) }
    }
}
final class SafetyTests: TreeCase {
    func testScanReviewAndDryRunChangeNothing() throws {
        try DemoTree.makeSample(root); let before = contents(), w = try Workspace(root, settings: settings)
        try w.scan(); try w.tidy(); let h = try accept(w); _ = try w.plan!.dryRun(h)
        XCTAssertEqual(contents(), before)
    }
    func testApplyThenUndoRestoresEveryByte() throws {
        let w = try sample(), before = contents(), h = try accept(w)
        _ = try w.applyPlan(h)
        let after = contents()
        XCTAssertNotEqual(after, before); XCTAssertEqual(after.values.sorted(), before.values.sorted(), "no file is lost or altered")
        _ = try w.undo(); XCTAssertEqual(contents(), before)
        XCTAssertTrue(Apply.history(root).first!.undone)
    }
    func testSecondTidyFindsNothing() throws { let w = try sample(); let h = try accept(w); _ = try w.applyPlan(h); let again = try w.tidy(); XCTAssertEqual(again.items.map(\.src), []) }
    func testOnlyAcceptedChangesMove() throws {
        let w = try sample(), p = w.plan!, one = p.items.first { $0.change == "rename" }!
        try p.set(one.id, .accepted); let before = contents(), h = try p.finalize(); _ = try w.applyPlan(h); let after = contents()
        XCTAssertEqual(Set(before.keys).subtracting(after.keys), [one.src]); XCTAssertEqual(Set(after.keys).subtracting(before.keys), [one.target])
    }
    func testNothingAcceptedMeansNothingToApply() throws { let w = try sample(), h = try w.plan!.finalize(); refuses("empty plan", [.invalid]) { _ = try w.applyPlan(h) } }
    func testWrongHashIsRefused() throws { let w = try sample(), before = contents(); _ = try accept(w); refuses("wrong hash") { _ = try w.applyPlan(String(repeating: "0", count: 64)) }; refuses("no hash") { _ = try w.applyPlan("") }; XCTAssertEqual(contents(), before) }
    func testEditedPlanFileIsRefused() throws {
        let w = try sample(), h = try accept(w); try w.plan!.save(); let path = ReviewPlan.path(root), before = contents()
        let t = FS.text(path)!, name = w.plan!.items.last!.name
        try FS.writePrivate(path, t.replacingOccurrences(of: "\"\(name)\"", with: "\"changed by hand.txt\"")); XCTAssertNotEqual(FS.text(path), t)
        refuses("tampered plan") { let p = try ReviewPlan.load(path); _ = try p.apply(h) }; XCTAssertEqual(contents(), before)
    }
    func testFileChangedAfterReviewIsRefused() throws {
        let w = try sample(), h = try accept(w), victim = w.plan!.items.first { $0.change == "rename" }!.src
        try Data("something else".utf8).write(to: URL(fileURLWithPath: root + "/" + victim)); let before = contents()
        refuses("changed file") { _ = try w.applyPlan(h) }; XCTAssertEqual(contents(), before)
    }
    func testNeverOverwrites() throws {
        let w = try sample(), h = try accept(w), i = w.plan!.items.first { $0.change == "rename" }!
        try put(i.target, "already here"); let before = contents()
        refuses("target exists") { _ = try w.applyPlan(h) }; XCTAssertEqual(contents(), before)
        XCTAssertEqual(FS.text(root + "/" + i.target), "already here")
    }
    func testNothingLeavesTheFolder() throws {
        try put("a.txt", "a")
        for bad in ["../out.txt", "/tmp/out.txt", "x/../../out.txt"] { refuses(bad) { _ = try Apply.paths(root, [(src: "a.txt", dst: bad)], label: "test") } }
        XCTAssertEqual(contents().count, 1); XCTAssertFalse(FS.lexists(root.parentRel + "/out.txt"))
    }
    func testSymlinksAreNotFollowed() throws {
        let out = root.parentRel + "/outside"; try FS.mkdirs(out); try Data("private".utf8).write(to: URL(fileURLWithPath: out + "/secret.txt")); try put("a.txt", "a")
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: out)
        let w = try Workspace(root, settings: settings); XCTAssertEqual(try w.scan().files.map(\.rel), ["a.txt"])
        refuses("through a link") { _ = try Apply.paths(root, [(src: "a.txt", dst: "link/a.txt")], label: "test") }
        refuses("from a link") { _ = try Apply.paths(root, [(src: "link/secret.txt", dst: "secret.txt")], label: "test") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out), ["secret.txt"])
    }
    func testFailureInTheMiddleRollsBack() throws {
        try put("a.txt", "a"); try put("b.txt", "b"); try put("locked/c.txt", "c"); let before = contents()
        chmod(root + "/locked", 0o500); defer { chmod(root + "/locked", 0o700) }
        refuses("read-only folder") { _ = try Apply.paths(root, [(src: "a.txt", dst: "x/a.txt"), (src: "b.txt", dst: "x/b.txt"), (src: "locked/c.txt", dst: "x/c.txt")], label: "test") }
        XCTAssertEqual(contents(), before)
    }
    func testCancelInTheMiddleRollsBack() throws {
        let w = try sample(), h = try accept(w), before = contents(), op = Operation("apply"); op.cancel()
        refuses("cancelled", [.cancelled]) { _ = try w.applyPlan(h, op: op) }; XCTAssertEqual(contents(), before); XCTAssertTrue(Apply.incomplete(root).isEmpty)
    }
    func testSeparateCopyLeavesTheOriginal() throws {
        let w = try sample(), h = try accept(w), before = contents(), dest = root.parentRel + "/Copy"
        _ = try w.applyPlan(h, copyTo: dest); XCTAssertEqual(contents(), before); XCTAssertEqual(contents(dest).values.sorted(), before.values.sorted())
        refuses("copy onto a full folder") { _ = try w.applyPlan(h, copyTo: dest) }; refuses("copy inside the folder") { _ = try w.applyPlan(h, copyTo: root + "/inside") }
    }
    func testUndoLeavesFilesChangedLater() throws {
        let w = try sample(), h = try accept(w), i = w.plan!.items.first { $0.change == "rename" }!; _ = try w.applyPlan(h)
        try put(i.src, "a new file in the old place"); _ = try? w.undo()
        XCTAssertEqual(FS.text(root + "/" + i.src), "a new file in the old place")
    }
    func testKilledApplyIsRecovered() throws {
        let exe = Bundle(for: SafetyTests.self).bundleURL.deletingLastPathComponent().path + "/nestoractl"
        guard FS.isFile(exe) else { throw XCTSkip("the helper was not built") }
        for i in 0..<3000 { try put("in/2024-01-0\(i % 9 + 1) note \(i).txt", "note \(i)") }
        let w = try Workspace(root, settings: settings); try w.scan(); try w.tidy(); let h = try accept(w); try w.plan!.save(); let before = contents()
        XCTAssertEqual(w.plan!.items.count, 3000)
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = ["apply-plan", root, "--hash", h, "--yes"]; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        let end = Date().addingTimeInterval(20)
        while Date() < end, p.isRunning, FS.lexists(root + "/in/" + w.plan!.items[400].src.baseName) { usleep(500) }
        kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
        try XCTSkipIf(contents() == before || Apply.incomplete(root).isEmpty, "the apply was not caught in the middle")
        XCTAssertEqual(contents().count, 3000, "nothing is lost even before recovery")
        refuses("a new apply before recovery") { _ = try w.applyPlan(h) }
        _ = try Apply.recover(root); XCTAssertEqual(contents(), before); XCTAssertTrue(Apply.incomplete(root).isEmpty)
    }
    // MARK: identical files
    func testCopiesGoToDuplicatesAndTheKeeperStays() throws {
        try put("Report.txt", "same"); try put("Downloads/Report (1).txt", "same"); try put("Other.txt", "different")
        let w = try Workspace(root, settings: settings); try w.scan(); try w.tidy(); let i = w.plan!.items.filter { $0.change == "identical" }
        XCTAssertEqual(i.map(\.src), ["Downloads/Report (1).txt"]); XCTAssertEqual(i[0].target, "_Duplicates/Downloads/Report (1).txt"); XCTAssertEqual(i[0].keeper, "Report.txt")
        _ = try w.plan!.nextKeeper(i[0].id); XCTAssertEqual(w.plan!.items.first { $0.change == "identical" }?.src, "Report.txt")
    }
    func testTrashIsForOneRunAndCanBeUndone() throws {
        try put("Report.txt", "same"); try put("Downloads/Report (1).txt", "same"); let before = contents(), s = settings, w = try Workspace(root, settings: s); try w.scan()
        var c = TidyConfig(settings: s); c.identical = "trash"; try w.tidy(c); let h = try accept(w); _ = try w.applyPlan(h)
        XCTAssertFalse(FS.lexists(root + "/Downloads/Report (1).txt")); XCTAssertEqual(contents(TreeCase.home + "/trash").values.contains(before["Report.txt"]!), true)
        _ = try w.undo(); XCTAssertEqual(contents(), before)
        XCTAssertEqual(TidyConfig(settings: s).identical, "consolidate", "the choice is not remembered")
    }
    func testPermanentDeleteNeedsTheTypedWords() throws {
        try put("Report.txt", "same"); try put("Downloads/Report (1).txt", "same"); let w = try Workspace(root, settings: settings); try w.scan()
        var c = TidyConfig(); c.identical = "permanent"; try w.tidy(c); let h = try accept(w), before = contents()
        for say in [nil, "yes", "permanently delete 1 files", "PERMANENTLY DELETE 2 FILES"] { refuses("\(say ?? "nothing")") { _ = try w.applyPlan(h, confirm: say) }; XCTAssertEqual(contents(), before) }
        _ = try w.applyPlan(h, confirm: "PERMANENTLY DELETE 1 FILES"); XCTAssertEqual(Set(contents().keys), ["Report.txt"])
    }
    func testDeleteIsRefusedWhenTheKeeperChanged() throws {
        try put("Report.txt", "same"); try put("Downloads/Report (1).txt", "same"); let w = try Workspace(root, settings: settings); try w.scan()
        var c = TidyConfig(); c.identical = "trash"; try w.tidy(c); let h = try accept(w); try put("Report.txt", "not the same any more"); let before = contents()
        _ = try? w.applyPlan(h); XCTAssertEqual(contents(), before, "the copy stays because it may be the last one")
    }
    // MARK: sensitive files
    func testSensitiveTextIsNeverStored() throws {
        let secret = "4111 1111 1111 1111", ssn = "219-09-9999"
        try put("card.txt", "Card number \(secret) expires 01/30 CVV 123"); try put("id.txt", "Social Security Number: \(ssn)"); try put("form.txt", "Routing number: 011000015 Account number: 000123456789")
        let log = ActivityLog(), w = try Workspace(root, settings: settings, log: log); try w.scan(); try w.tidy()
        XCTAssertGreaterThanOrEqual(w.plan!.items.filter { !$0.sensitive.isEmpty }.count, 1)
        let plan = FS.text(ReviewPlan.path(root))! + log.entries.map(\.text).joined() + w.plan!.lines.joined()
        for t in [secret, ssn, "000123456789", "011000015"] { XCTAssertFalse(plan.contains(t), "a match was written down") }
        XCTAssertTrue(w.plan!.items.allSatisfy { $0.sensitive.isEmpty || !$0.deletes })
        let h = try accept(w); _ = try w.applyPlan(h); XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root + "/_Sensitive_Data")[.posixPermissions] as? Int, 0o700)
    }
    // MARK: folders kept together
    func testProjectsVaultsAndBundlesStayWhole() throws {
        try put("Code/.git/HEAD", "ref"); try put("Code/2024-01-01 a  b.txt", "x"); try put("Notes/.obsidian/app.json", "{}"); try put("Notes/2024-01-01 day.md", "y"); try put("Tool.app/Contents/Info.plist", "z"); try put("Tool.app/Contents/2024-01-01 x.txt", "z"); try put("2024-01-01 loose.txt", "q")
        let w = try Workspace(root, settings: settings); try w.scan(); try w.tidy()
        XCTAssertEqual(w.plan!.items.map(\.src), ["2024-01-01 loose.txt"])
        for s in ["Code/2024-01-01 a  b.txt", "Notes/2024-01-01 day.md", "Tool.app/Contents/2024-01-01 x.txt"] { refuses(s) { _ = try Apply.paths(root, [(src: s, dst: "moved.txt")], label: "test") } }
    }
    func testAnOpenedProjectRootIsStillTidied() throws { try put(".git/HEAD", "ref"); try put("2024-01-01 loose.txt", "q"); let w = try Workspace(root, settings: settings); try w.scan(); try w.tidy(); XCTAssertEqual(w.plan!.items.map(\.src), ["2024-01-01 loose.txt"], "only projects inside the chosen folder are locked") }
    func testProtectedPlacesAreRefused() throws { for p in ["/", "/System", "/Library", FS.home, FS.home + "/Library", FS.home + "/Library/Preferences"] { refuses(p) { _ = try Workspace(p, settings: settings) } } }
    // MARK: parts
    func testPartsRunOneAtATime() throws {
        try DemoTree.makeSample(root); let before = contents(), w = try Workspace(root, settings: settings); try w.scan()
        var ps = try Partition.build(root, by: "both", maxFiles: 50); try ps.save()
        XCTAssertEqual(ps.parts.first?.id, "dupes"); XCTAssertEqual(ps.parts.last?.id, "final")
        var applied = 0, seen = 0
        while let n = ps.next, seen < 40 {
            seen += 1; try w.tidy(try ps.config(n.id, TidyConfig(settings: settings)))
            if w.plan!.items.isEmpty { var q = Partition.load(root)!; if !(q.parts.first { $0.id == n.id }!.finished) { try q.mark(n.id, "done"); try q.save() } } else { let h = try accept(w); _ = try w.applyPlan(h); applied += 1 }
            ps = Partition.load(root)!   // picked up from disk every time, as after a restart
        }
        XCTAssertNil(ps.next); XCTAssertGreaterThan(applied, 1); XCTAssertEqual(try w.tidy().items.map(\.src), [])
        for _ in 0..<applied { _ = try w.undo() }; XCTAssertEqual(contents(), before)
    }
    // MARK: hand-off
    func testHandoffNeedsTheListHashAndNeverWritesToTheVault() throws {
        let vault = root.parentRel + "/Vault", files = root.parentRel + "/Files"; for d in [vault, files] { try FS.mkdirs(d) }; try Data("n".utf8).write(to: URL(fileURLWithPath: vault + "/note.md"))
        try put("Garden notes.md", "Project notes for the garden"); try put("map.pdf", "x")
        let s = settings; s.set("handoff.vault", .string(vault)); s.set("handoff.files_dir", .string(files)); s.set("handoff.staging", .string(root.parentRel + "/Export"))
        let w = try Workspace(root, settings: s); try w.scan(); try w.deepScan(); let h = try accept(w), v = contents(vault), before = contents()
        let m = try Handoff.manifest(w.plan!, h, s); XCTAssertEqual(m.entries.count, w.plan!.count(.accepted))
        refuses("no approval") { _ = try Handoff.export(w.plan!, h, approve: "", s) }; refuses("wrong approval") { _ = try Handoff.export(w.plan!, h, approve: "000000000000", s) }
        let r = try Handoff.export(w.plan!, h, approve: String(m.hash.prefix(12)), s)
        XCTAssertGreaterThan(r.count, 0); XCTAssertTrue(r.folder.isUnder(root.parentRel + "/Export")); XCTAssertEqual(contents(vault), v); XCTAssertEqual(contents(files), [:]); XCTAssertEqual(contents(), before)
    }
    func testSbParaIsOptionalAndReadOnlyByDefault() throws {
        let s = settings; XCTAssertNil(SbPara.find(s)); refuses("not installed", [.missing]) { _ = try SbPara.run("list", approved: false, s) }
        let tool = root.parentRel + "/sb-para"; try Data("#!/bin/sh\necho ran \"$@\"\n".utf8).write(to: URL(fileURLWithPath: tool)); chmod(tool, 0o755); s.set("sbpara.path", .string(tool)); s.set("sbpara.staging", .string(root.parentRel + "/stage"))
        XCTAssertEqual(try SbPara.run("list", approved: false, s).code, 0)
        for c in SbPara.writes { refuses(c, [.approval]) { _ = try SbPara.run(c, number: c == "apply" ? 1 : nil, approved: false, s) } }
    }
}
