// Features one by one: models stay local and optional, scans resume, settings survive, readers read, exports are well formed.
import XCTest
import Network
import CoreGraphics
import ImageIO
@testable import NestoraCore

/// A pretend model server on this Mac only. It answers from a closure and remembers what it was asked.
final class PretendServer: @unchecked Sendable {
    let listener: NWListener, lock = NSLock()
    private var log: [(String, String)] = []
    var seen: [(path: String, body: String)] { lock.withLock { log.map { ($0.0, $0.1) } } }
    let answer: @Sendable (String, String) -> String?
    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)" }
    init(_ answer: @escaping @Sendable (String, String) -> String?) throws {
        self.answer = answer
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        let up = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { up.signal() } }
        listener.newConnectionHandler = { [weak self] c in c.start(queue: .global()); self?.read(c, Data()) }
        listener.start(queue: .global())
        guard up.wait(timeout: .now() + 5) == .success else { throw XCTSkip("no local port available") }
    }
    func stop() { listener.cancel() }
    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] d, _, done, _ in
            guard let self else { return }
            let all = had + (d ?? Data())
            guard let cut = all.range(of: Data("\r\n\r\n".utf8)) else { if !done { self.read(c, all) }; return }
            let head = String(decoding: all[..<cut.lowerBound], as: UTF8.self), body = all[cut.upperBound...]
            let need = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            if body.count < need, !done { self.read(c, all); return }
            let path = String(head.split(separator: " ")[1]), text = String(decoding: body, as: UTF8.self)
            self.lock.withLock { self.log.append((path, text)) }
            let out = self.answer(path, text), data = Data((out ?? "{}").utf8)
            c.send(content: Data("HTTP/1.1 \(out == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n".utf8) + data, completion: .contentProcessed { _ in c.cancel() })
        }
    }
}

final class FeatureTests: TreeCase {
    func tool(_ exe: String, _ args: [String], at: String) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.currentDirectoryURL = URL(fileURLWithPath: at); p.standardOutput = FileHandle.nullDevice; try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0, exe) }
    func ollama(_ s: Settings, _ url: String) { s.set("llm.rules_only", false); s.set("llm.ollama_url", .string(url)); s.set("llm.lmstudio_url", "http://127.0.0.1:9") }
    static func chat(_ text: String) -> String { (["message": ["role": "assistant", "content": .string(text)], "done": true] as JSON).canonical }

    // MARK: models are local, optional and never downloaded
    func testCloudAddressesAreRefused() {
        for u in ["https://api.openai.com/v1", "https://api.x.ai", "http://example.com", "http://8.8.8.8:11434", "http://192.0.2.9:8080", "https://something.azure.com", "ftp://127.0.0.1", "http://localhost.example.com", "http://127.0.0.1.example.com", "http://[2001:db8::1]:80", ""] { refuses(u) { try LocalOnly.check(u) }; refuses(u) { _ = try ModelServer(api: .ollama, root: u, name: "x") } }
        for u in ["http://127.0.0.1:11434", "http://localhost:1234", "http://[::1]:11434", "http://127.0.0.2:8080", "http://10.1.2.3", "http://studio.local:1234"] { XCTAssertNoThrow(try LocalOnly.check(u), u) }
    }
    func testNoServerMeansRulesAndGuidance() throws {
        try DemoTree.makeSample(root); let s = settings; ollama(s, "http://127.0.0.1:9")
        XCTAssertTrue(ModelServer.discover(s).allSatisfy { !$0.reachable }); XCTAssertTrue(ModelServer.guidance.contains("Ollama") && ModelServer.guidance.contains("LM Studio"))
        let w = try Workspace(root, settings: s); try w.scan(); refuses("no server", [.model]) { _ = try w.model() }
        try w.rankWithModel(); XCTAssertEqual(w.strategies.count, 13); XCTAssertFalse(w.notes.isEmpty, "the user is told")
        var c = TidyConfig(settings: s); c.titles = true; XCTAssertGreaterThan(try w.tidy(c).items.count, 10, "tidy goes on by rules")
        XCTAssertTrue(Doctor.run(s).contains { $0.state == .optional }, "Check this Mac lists what is optional")
    }
    func testRulesOnlyIsTheFirstSetting() throws { XCTAssertEqual(settings["llm.rules_only"].flag, true); refuses("rules only", [.model]) { _ = try ModelServer.connect(self.settings) } }
    func testStudioIsUsedWhenOllamaDoesNotAnswer() throws {
        let srv = try PretendServer { p, _ in p == "/v1/models" ? #"{"data":[{"id":"pretend-chat"}]}"# : p == "/v1/chat/completions" ? #"{"choices":[{"message":{"content":"hello"}}]}"# : nil }; defer { srv.stop() }
        let s = settings; ollama(s, "http://127.0.0.1:9"); s.set("llm.lmstudio_url", .string(srv.url)); s.set("llm.model", "pretend-chat")
        let m = try ModelServer.connect(s); XCTAssertEqual(m.name, "LM Studio"); XCTAssertEqual(m.api, .openai); XCTAssertEqual(try m.chat(system: "a", user: "b"), "hello")
    }
    func testOllamaComesFirstAndNothingIsPulled() throws {
        let tags = #"{"models":[{"name":"pretend-chat:4b"}]}"#
        let srv = try PretendServer { p, _ in p == "/api/tags" ? tags : p == "/api/chat" ? FeatureTests.chat("ok") : p == "/api/generate" ? "{}" : nil }; defer { srv.stop() }
        let other = try PretendServer { _, _ in #"{"data":[{"id":"pretend-chat:4b"}]}"# }; defer { other.stop() }
        let s = settings; ollama(s, srv.url); s.set("llm.lmstudio_url", .string(other.url)); s.set("llm.model", "not-there:1b")
        refuses("missing model", [.model]) { _ = try ModelServer.connect(s) }
        s.set("llm.model", "pretend-chat:4b"); XCTAssertEqual(try ModelServer.connect(s).name, "Ollama"); XCTAssertTrue(other.seen.isEmpty)
        XCTAssertFalse(srv.seen.contains { $0.path.contains("pull") })
    }
    func testModelTitlesArePendingSuggestions() throws {
        let srv = try PretendServer { p, b in
            if p == "/api/tags" { return #"{"models":[{"name":"pretend-chat:4b"}]}"# }
            return p == "/api/chat" ? FeatureTests.chat(#"{"title":"Water Meter Reading","stem":"Water Meter Reading","files":[]}"#) : "{}" }; defer { srv.stop() }
        try DemoTree.makeSample(root); let s = settings; ollama(s, srv.url); s.set("llm.model", "pretend-chat:4b"); let before = contents()
        let w = try Workspace(root, settings: s); try w.scan(); var c = TidyConfig(settings: s); c.titles = true; let p = try w.tidy(c)
        XCTAssertTrue(p.items.allSatisfy { $0.status == .pending }); XCTAssertEqual(contents(), before)
        XCTAssertFalse(srv.seen.contains { $0.body.contains("4111") }, "card numbers are not sent, even to a local model")
    }

    func testClassifierReportAndRulesFirst() throws {
        let long = " This page was made up for a test and describes nobody at all, only a pretend household and its papers."
        try put("a.txt", "Allergy list." + long); try put("b.txt", "Diary." + long); try put("c.txt", "Diagnosis." + long)
        try DemoTree.pdf("Bank form. Routing number: 021000021 Account number: 000123456789 for the made-up person." + long).write(to: URL(fileURLWithPath: root + "/bank.pdf"))
        var asked: [String] = [], c = TidyConfig(settings: settings); c.sensitiveAI = true
        let p = try Tidy.scan(root, c, settings: settings, sensitiveFn: { t in
            asked.append(t); return SensitiveHit(category: t.contains("Diary") ? "Other" : "Medical", rule: "local-classifier", confidence: t.contains("Allergy") ? 0.7 : 0.85, reason: "ai_classifier") })
        let r = p.report["sensitive"]
        XCTAssertEqual(asked.count, 3); XCTAssertFalse(asked.contains { $0.contains("Routing") }, "a bank form the rules know is not shown to the model")
        XCTAssertEqual(r["files"].strings, ["bank.pdf", "c.txt"])
        XCTAssertEqual(r["ai"], ["asked": 3, "cached": 0, "found": 1, "report_only": 2, "min": 0.8, "other": false, "model": "test"])
        XCTAssertEqual(r["report_only_by_reason"], ["ai_low_confidence": 1, "ai_other": 1]); XCTAssertEqual(r["ai_report_only"], ["Medical": 1, "Other": 1])
        XCTAssertNil(r["ai_report_only_by_reason"].str); XCTAssertFalse(r.canonical.contains("ai_report_only_by_reason")); XCTAssertFalse(r.canonical.contains("weak_groups"))
    }

    // MARK: swap protection
    func testSwapWarnsThenStops() throws {
        var used = 100.0; let g = SwapGuard(warnMB: 512, stopMB: 1024) { used }
        XCTAssertEqual(g.check(), .ok); used = 700; XCTAssertEqual(g.check(), .warn); XCTAssertEqual(g.check(), .ok, "one warning is enough"); used = 1124; XCTAssertEqual(g.check(), .stop); XCTAssertEqual(g.growth, 1024)
        XCTAssertEqual(SwapGuard(warnMB: 0, stopMB: 0) { 9999 }.check(), .off); refuses("stop below warn") { try SwapGuard.validate(warn: 900, stop: 100) }
        XCTAssertNotNil(SwapGuard.usedMB())
    }
    func testSwapStopKeepsWorkAndContinues() throws {
        let meter = root.parentRel + "/meter"; try Data("10".utf8).write(to: URL(fileURLWithPath: meter)); setenv("NESTORA_SWAP_SIM", meter, 1); defer { unsetenv("NESTORA_SWAP_SIM") }
        let count = Counter(), srv = try PretendServer { p, b in
            if p == "/api/tags" { return #"{"models":[{"name":"pretend-chat:4b"}]}"# }
            guard p == "/api/chat" else { return "{}" }
            if count.next() == 3 { try? Data("5000".utf8).write(to: URL(fileURLWithPath: meter)) }
            return FeatureTests.chat(#"{"files":[]}"#) }; defer { srv.stop() }
        try DemoTree.makeSample(root); let s = settings; ollama(s, srv.url); s.set("llm.model", "pretend-chat:4b"); let before = contents(), w = try Workspace(root, settings: s); try w.scan()
        var c = DeepConfig(settings: s); c.chatModel = "pretend-chat:4b"; c.ocr = false
        refuses("swap grew", [.swapStop]) { _ = try w.deepScan(c) }
        let first = srv.seen.filter { $0.path == "/api/chat" }.count; XCTAssertLessThan(first, 10); XCTAssertEqual(contents(), before)
        try Data("10".utf8).write(to: URL(fileURLWithPath: meter)); XCTAssertGreaterThan(try w.deepScan(c).items.count, 100, "the scan finishes the second time")
    }

    // MARK: index
    func testIndexReusesAndNoticesChanges() throws {
        try DemoTree.makeSample(root); let a = try ContentIndex.build(root); XCTAssertEqual(a.files, 248); XCTAssertEqual(a.hashed, 248)
        let b = try ContentIndex.build(root); XCTAssertEqual(b.hashed, 0); XCTAssertEqual(b.reused, 248)
        try put("Documents/Lease.pdf", "changed"); let c = try ContentIndex.build(root); XCTAssertEqual(c.hashed, 1)
        XCTAssertFalse(ContentIndex.path(for: root).hasPrefix(root), "the index is outside the folder")
    }
    func testInterruptedIndexContinues() throws {
        try DemoTree.makeSample(root); let op = Operation("index"); op.cancel(); refuses("cancelled", [.cancelled]) { _ = try ContentIndex.build(self.root, op: op) }
        XCTAssertEqual(try ContentIndex.build(root).files, 248)
    }

    // MARK: settings
    func testSettingsSurviveAndBadFilesDoNotCrash() throws {
        let s = settings; s.set("theme", "huddy-slate"); s.set("swap.warn_mb", 256.0); s.addRecent("/Sample/One", note: "1 file"); s.save()
        let t = Settings(path: s.path); XCTAssertEqual(t["theme"].text, "huddy-slate"); XCTAssertEqual(t["swap.warn_mb"].num, 256); XCTAssertEqual(t["recent_folders"].arr.count, 1)
        try Data("{ not json".utf8).write(to: URL(fileURLWithPath: s.path)); let u = Settings(path: s.path); XCTAssertFalse(u.error.isEmpty); XCTAssertEqual(u["theme"].text, "system")
        t.reset(); XCTAssertEqual(Settings(path: s.path)["theme"].text, "system")
    }

    // MARK: search, tags, ignore, reports, watching
    func testSearchWordsTagsAndIgnore() throws {
        try DemoTree.makeSample(root); try put(".dirlumeignore", "Photos/\n*.mov\n"); let w = try Workspace(root, settings: settings); try w.scan()
        XCTAssertFalse(w.tree!.files.contains { $0.rel.hasPrefix("Photos/") || $0.ext == "mov" })
        let pdf = try w.search("invoice ext:pdf"); XCTAssertFalse(pdf.isEmpty); XCTAssertTrue(pdf.allSatisfy { $0.ext == "pdf" })
        XCTAssertTrue(try w.search("invoice after:2025-01-01 -boiler").allSatisfy { !$0.name.contains("Boiler") }); XCTAssertFalse(try w.search("dup:yes").isEmpty)
        try w.tag([pdf[0].id], "paid"); XCTAssertEqual(try w.search("tag:paid").map(\.id), [pdf[0].id]); try w.tag([pdf[0].id], "paid", remove: true); XCTAssertTrue(try w.search("tag:paid").isEmpty)
    }
    func testReportsAreWellFormed() throws {
        try DemoTree.makeSample(root); let w = try Workspace(root, settings: settings); try w.scan(); let p = try w.propose("para")
        for f in Report.formats { XCTAssertGreaterThan(try Report.write(w.tree!, p, w.facts, f).count, 1000, f) }
        XCTAssertNoThrow(try JSON.parse(try Report.write(w.tree!, p, w.facts, "json"))); XCTAssertEqual(try Report.write(w.tree!, p, w.facts, "csv").trimmed.components(separatedBy: "\n").count, 249)
        let st = FolderStats(w.tree!, w.facts); XCTAssertEqual(st.files, 248); XCTAssertEqual(st.zeroByte, 2)
    }
    func testWatchingOnlyReports() throws {
        try DemoTree.makeSample(root); let w = Watcher(root); XCTAssertTrue(w.poll().isEmpty); try put("Downloads/new note.txt", "new"); let c = w.poll()
        XCTAssertEqual(c.added, ["Downloads/new note.txt"]); XCTAssertTrue(FS.isFile(root + "/Downloads/new note.txt")); XCTAssertTrue(w.poll().isEmpty)
    }

    // MARK: rules, corpora, sessions
    func testRulePackRefusesMistakes() throws {
        XCTAssertNoThrow(try RulePack(RulePack.defaultText, name: "built in"))
        for bad in ["rules: 5", "nonsense", "version: 1\nrules:\n  - id: a\n    when: {unknown_key: x}\n    to: X\n", RulePack.defaultText.replacingOccurrences(of: "folder:", with: "folder: ../../x #")] where bad != RulePack.defaultText { refuses(bad.cprefix(30)) { _ = try RulePack(bad, name: "bad") } }
        refuses("bad pattern") { try UserRule(name: "x", conditions: [.init(field: "name", op: "matches", value: "([")], actions: [.init(type: "move", to: "X")]).validate() }
        refuses("outside") { try UserRule(name: "x", conditions: [.init(field: "ext", op: "is", value: "pdf")], actions: [.init(type: "move", to: "../X")]).validate() }
    }
    func testRulesCorpusHasThePublishedCounts() throws {
        let dir = root.parentRel + "/Corpus"; _ = try DemoTree.makeRulesCorpus(dir); let r = try RulesFirst.propose(dir)
        for (k, v) in DemoTree.expected { XCTAssertEqual(r.counts[k], v, k) }
        XCTAssertTrue(r.plan.items.allSatisfy { $0.status == .pending })
    }
    func testSessionsKeepProposals() throws {
        try DemoTree.makeSample(root); let w = try Workspace(root, settings: settings); try w.scan(); let p = try w.propose("para"), f = root.parentRel + "/one.nestora.json"
        try w.saveSession(f); let x = try Workspace.openSession(f, settings: settings); XCTAssertEqual(x.proposals.first?.targets, p.targets)
    }

    // MARK: readers
    func testOfficeFilesAreRead() throws {
        let parts: [(String, String, String)] = [
            ("notes.docx", "word/document.xml", #"<w:document xmlns:w="x"><w:body><w:p><w:r><w:t>Kiln schedule for spring</w:t></w:r></w:p></w:body></w:document>"#),
            ("table.xlsx", "xl/sharedStrings.xml", #"<sst><si><t>Kiln schedule for spring</t></si></sst>"#),
            ("talk.pptx", "ppt/slides/slide1.xml", #"<p:sld xmlns:p="x" xmlns:a="y"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Kiln schedule for spring</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"#)]
        for (name, inner, xml) in parts {
            let work = root.parentRel + "/zip-" + name; try FS.mkdirs((work + "/" + inner).parentRel); try Data(xml.utf8).write(to: URL(fileURLWithPath: work + "/" + inner))
            if name.hasSuffix("xlsx") { try FS.mkdirs(work + "/xl/worksheets"); try Data(#"<worksheet><sheetData><row><c t="s"><v>0</v></c></row></sheetData></worksheet>"#.utf8).write(to: URL(fileURLWithPath: work + "/xl/worksheets/sheet1.xml")) }
            func add(_ rel: String, _ x: String) throws { try FS.mkdirs((work + "/" + rel).parentRel); try Data(x.utf8).write(to: URL(fileURLWithPath: work + "/" + rel)) }
            if name.hasSuffix("xlsx") { try add("xl/workbook.xml", #"<workbook xmlns:r="r"><sheets><sheet name="Plan" r:id="r1"/></sheets></workbook>"#); try add("xl/_rels/workbook.xml.rels", #"<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>"#) }
            if name.hasSuffix("pptx") { try add("ppt/presentation.xml", #"<p:presentation xmlns:p="x" xmlns:r="r"><p:sldIdLst><p:sldId id="256" r:id="r1"/></p:sldIdLst></p:presentation>"#); try add("ppt/_rels/presentation.xml.rels", #"<Relationships><Relationship Id="r1" Target="slides/slide1.xml"/></Relationships>"#) }
            try tool("/usr/bin/zip", ["-qr", root + "/" + name, "."], at: work)
            let x = Extract.extract(root + "/" + name, ext: name.rpart(".").tail, size: 2000); XCTAssertTrue(x.text.contains("Kiln schedule for spring"), "\(name): \(x.text)")
        }
        try put("broken.docx", "not a zip"); XCTAssertEqual(Extract.extract(root + "/broken.docx", ext: "docx", size: 9).text, "")
    }
    func testPdfPhotoAndPictureTextAreRead() throws {
        try DemoTree.pdf("Water meter reading for March").write(to: URL(fileURLWithPath: root + "/a.pdf")); XCTAssertTrue(Extract.extract(root + "/a.pdf", ext: "pdf", size: 900).text.contains("Water meter reading"))
        let c = CGContext(data: nil, width: 900, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 240))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "GARDEN PLAN 2025", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 80, nil)])); c.textPosition = CGPoint(x: 40, y: 90); CTLineDraw(line, c)
        let u = URL(fileURLWithPath: root + "/p.jpg"), d = CGImageDestinationCreateWithURL(u as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:08:02 10:11:12"]] as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(d))
        XCTAssertTrue(Extract.extract(u.path, ext: "jpg", size: 9000).meta.canonical.contains("2024"), "date taken")
        XCTAssertFalse(Extract.extract(u.path, ext: "jpg", size: 9000).text.contains("GARDEN"), "pictures are read only when asked")
        XCTAssertTrue(Extract.extract(u.path, ext: "jpg", size: 9000, ocr: true).text.uppercased().contains("GARDEN PLAN"))
    }

    // MARK: graphs and naming
    func testGraphsDrawAndExport() throws {
        try DemoTree.makeSample(root); let w = try Workspace(root, settings: settings), t = FolderNode.current(try w.scan())
        let d = Graph2D.draw(t, size: CGSize(width: 900, height: 600)), s = Graph3D(t).draw(size: CGSize(width: 900, height: 600))
        for x in [d, s] { XCTAssertTrue(x.svg.hasPrefix("<svg")); XCTAssertNoThrow(try XMLDocument(xmlString: x.svg)); let q = x.png()!, i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(q as CFData, nil)!, 0, nil)!; XCTAssertEqual(i.width, 1800) }
        XCTAssertGreaterThan(s.marks.count, 248, "every file has a point")
        var c = Camera(); c.yaw = 1.4; XCTAssertNotEqual(Graph3D(t).draw(size: CGSize(width: 900, height: 600), camera: c).svg, s.svg)
    }
    func testNamingPresetsAndPortability() throws {
        XCTAssertEqual(Naming.presets.count, 11)
        for p in Naming.presets { var n = try NamingConvention(preset: p.id); try n.validate() }
        var c = NamingConvention(); c.template = "{oops}"; refuses("unknown word") { try c.validate() }
        XCTAssertEqual(Names.findDate("minutes 2025-03-14 final"), "2025-03-14")
    }
}
final class Counter: @unchecked Sendable { private let l = NSLock(); private var n = 0; func next() -> Int { l.withLock { n += 1; return n } } }
