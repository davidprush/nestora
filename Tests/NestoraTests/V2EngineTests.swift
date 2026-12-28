// Nestora 2.0.0 Core engine tests: FSEvents Watcher, bounded Scanner, cached parallel Identical & Similar (+ dHash),
// explicit ConflictPolicies, and AI Budgets + Content-Hash Cache + Confidence Gating (100% offline/deterministic).
import XCTest
import Foundation
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif
@testable import NestoraCore

final class V2EngineTests: XCTestCase {
    private var root = ""

    override func setUp() {
        root = NSTemporaryDirectory() + "nestora-v2-core-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
    }

    func testFSEventsWatcherCoalescesAndStopsCleanly() throws {
        let dir = root + "/watch"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let w = Watcher(dir, every: 0.25)
        XCTAssertEqual(w.backend, "FSEvents")
        XCTAssertFalse(w.isWatching)

        let exp = expectation(description: "FSEvents delivers coalesced file addition")
        let lock = NSLock()
        var received: [String] = []
        w.start { change in
            lock.lock()
            received.append(contentsOf: change.added)
            let hit = received.contains("new_note.txt")
            lock.unlock()
            if hit { exp.fulfill() }
        }
        XCTAssertTrue(w.isWatching)
        // Write a file after stream is live
        try "hello fsevents".write(toFile: dir + "/new_note.txt", atomically: true, encoding: .utf8)
        wait(for: [exp], timeout: 5.0)
        w.stop()
        XCTAssertFalse(w.isWatching)
    }

    func testScannerBoundedConcurrency() throws {
        XCTAssertLessThanOrEqual(Scanner.defaultWorkerCap(0), 6)
        XCTAssertEqual(Scanner.defaultWorkerCap(2), 2)
        let dir = root + "/scan"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0..<24 {
            try "Invoice #\(i) total due".write(toFile: dir + "/invoice_\(i).txt", atomically: true, encoding: .utf8)
        }
        var cfg = ScanConfig()
        cfg.workers = 2
        cfg.useCache = false
        let tree = try Scanner.scan(dir, cfg)
        XCTAssertEqual(tree.files.count, 24)
        XCTAssertTrue(tree.files.allSatisfy { $0.excerpt.contains("Invoice") })
    }

    func testIdenticalBoundedParallelAndPersistentCache() throws {
        let dir = root + "/dedupe"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let payload = String(repeating: "NESTORA-DUP-BLOCK-", count: 5000)
        try payload.write(toFile: dir + "/master.txt", atomically: true, encoding: .utf8)
        try payload.write(toFile: dir + "/master copy.txt", atomically: true, encoding: .utf8)
        try "unique content".write(toFile: dir + "/unique.txt", atomically: true, encoding: .utf8)

        let cachePath = root + "/id-cache.sqlite"
        let first = try Identical.scan(dir, cachePath: cachePath, useCache: true, workers: 2)
        XCTAssertEqual(first.groups.count, 1)
        XCTAssertEqual(first.groups[0].keeper, "master.txt")
        XCTAssertEqual(first.counts["cache_hits"], 0)
        XCTAssertGreaterThan(first.counts["cache_misses"] ?? 0, 0)

        let second = try Identical.scan(dir, cachePath: cachePath, useCache: true, workers: 2)
        XCTAssertEqual(second.groups.count, 1)
        XCTAssertGreaterThan(second.counts["cache_hits"] ?? 0, 0)
        XCTAssertEqual(second.counts["cache_misses"], 0)
    }

    func testSimilarStemsAndPerceptualImageDHash() throws {
        let dir = root + "/similar"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "a".write(toFile: dir + "/quarterly_budget_report_v1.txt", atomically: true, encoding: .utf8)
        try "b".write(toFile: dir + "/quarterly_budget_report_v2.txt", atomically: true, encoding: .utf8)
        try "c".write(toFile: dir + "/completely_different_notes.txt", atomically: true, encoding: .utf8)

        #if canImport(CoreGraphics) && canImport(ImageIO)
        func writePNG(_ path: String, shade: UInt8) throws {
            let w = 32, h = 32
            var pixels = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w { pixels[y * w + x] = UInt8((Int(x * 7) + Int(shade)) % 256) } }
            let cs = CGColorSpaceCreateDeviceGray()
            let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            let img = ctx.makeImage()!
            let url = URL(fileURLWithPath: path) as CFURL
            let dst = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dst, img, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dst))
        }
        try writePNG(dir + "/photo_a.png", shade: 10)
        try writePNG(dir + "/photo_b.png", shade: 11)
        #endif

        let tree = try Scanner.scan(dir, ScanConfig())
        let stemGroups = Similar.groups(tree, includeImages: false, workers: 2)
        XCTAssertTrue(stemGroups.contains { $0.contains("quarterly_budget_report_v1.txt") && $0.contains("quarterly_budget_report_v2.txt") })

        #if canImport(CoreGraphics) && canImport(ImageIO)
        let dhashCache = root + "/dhash.sqlite"
        let imgGroups = Similar.imageGroups(tree, maxDistance: 5, cachePath: dhashCache, workers: 2)
        XCTAssertEqual(imgGroups.count, 1)
        XCTAssertEqual(imgGroups[0], ["photo_a.png", "photo_b.png"])
        #endif
    }

    func testConflictPoliciesAllFiveModesAndUndo() throws {
        func makeCase(_ name: String) throws -> String {
            let d = root + "/conflict-" + name
            try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
            try "older-small".write(toFile: d + "/target.txt", atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: d + "/target.txt")
            try "newer-much-larger-payload".write(toFile: d + "/incoming.txt", atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_750_000_000)], ofItemAtPath: d + "/incoming.txt")
            return d
        }

        // 1. skip
        let dSkip = try makeCase("skip")
        let (_, rSkip) = try Apply.applyWithConflictPolicy(dSkip, [("incoming.txt", "target.txt")], policy: .skip, label: "skip")
        XCTAssertEqual(rSkip.skipped.count, 1)
        XCTAssertEqual(try String(contentsOfFile: dSkip + "/target.txt", encoding: .utf8), "older-small")

        // 2. rename
        let dRen = try makeCase("rename")
        let (jRen, rRen) = try Apply.applyWithConflictPolicy(dRen, [("incoming.txt", "target.txt")], policy: .rename, label: "rename")
        XCTAssertEqual(rRen.pairs.first?.dst, "target-2.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dRen + "/target-2.txt"))
        _ = try Apply.undo(dRen, journal: jRen)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dRen + "/incoming.txt"))

        // 3. prompt refuses silent overwrite
        let dPrompt = try makeCase("prompt")
        XCTAssertThrowsError(try Apply.applyWithConflictPolicy(dPrompt, [("incoming.txt", "target.txt")], policy: .prompt, label: "prompt"))

        // 4. keepNewest archives superseded target in _Conflicts/ and supports full undo
        let dNew = try makeCase("newest")
        let (jNew, rNew) = try Apply.applyWithConflictPolicy(dNew, [("incoming.txt", "target.txt")], policy: .keepNewest, label: "newest")
        XCTAssertEqual(rNew.superseded.count, 1)
        XCTAssertEqual(try String(contentsOfFile: dNew + "/target.txt", encoding: .utf8), "newer-much-larger-payload")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dNew + "/_Conflicts/target.txt"))
        _ = try Apply.undo(dNew, journal: jNew)
        XCTAssertEqual(try String(contentsOfFile: dNew + "/target.txt", encoding: .utf8), "older-small")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dNew + "/incoming.txt"))

        // 5. keepLargest keeps larger incoming and archives smaller target
        let dLarge = try makeCase("largest")
        let (_, rLarge) = try Apply.applyWithConflictPolicy(dLarge, [("incoming.txt", "target.txt")], policy: .keepLargest, label: "largest")
        XCTAssertEqual(rLarge.superseded.count, 1)
        XCTAssertEqual(try String(contentsOfFile: dLarge + "/target.txt", encoding: .utf8), "newer-much-larger-payload")
    }

    func testAIBudgetsCacheAndConfidenceGating() throws {
        let budgetPath = root + "/ai-budget.json"
        let cfg = AIBudgetConfig(perRunTokens: 500, dailyTokens: 1000, perRunCalls: 2, dailyCalls: 5, cacheEnabled: true, confidenceThreshold: 0.85, minReviewConfidence: 0.60, autoApplyAboveThreshold: true)
        let mgr = AIBudgetManager(config: cfg, path: budgetPath)
        mgr.beginRun()

        XCTAssertTrue(mgr.canSpend(estimatedTokens: 300).allowed)
        mgr.recordCall(tokens: 300)
        XCTAssertFalse(mgr.canSpend(estimatedTokens: 300).allowed, "exceeds per-run token cap of 500")
        XCTAssertTrue(mgr.canSpend(estimatedTokens: 150).allowed)
        mgr.recordCall(tokens: 150)
        XCTAssertFalse(mgr.canSpend(estimatedTokens: 10).allowed, "exceeds per-run call cap of 2")

        // Content-hash cache
        let cache = try AIResultCache(root + "/ai-cache.sqlite")
        let k = AIResultCache.key(contentHash: "abc123", promptHash: "p1", model: "mock-local", strategy: "hybrid")
        XCTAssertNil(cache.get(key: k))
        cache.put(key: k, value: ["topic": "Finance", "confidence": 0.94], tokens: 120)
        let hit = cache.get(key: k)
        XCTAssertEqual(hit?.value["topic"].text, "Finance")
        XCTAssertEqual(hit?.tokens, 120)
        mgr.recordCacheHit(savedTokens: 120)
        XCTAssertEqual(mgr.snapshot.tokensSaved, 120)

        // Confidence gating: >= 0.85 auto-accepts (non-deletes only), 0.60..0.84 routes to Review, < 0.60 holds, deletes never auto-accept
        let gate = ConfidenceGate(config: cfg)
        XCTAssertEqual(gate.evaluate(confidence: 0.92), .autoApply)
        XCTAssertEqual(gate.evaluate(confidence: 0.72), .review)
        XCTAssertEqual(gate.evaluate(confidence: 0.45), .hold)

        let plan = ReviewPlan(root: root, targets: ParaTargets(json: [:]))
        var hi = PlanItem(); hi.id = "1"; hi.confPara = 0.95; hi.confName = 0.95
        var mid = PlanItem(); mid.id = "2"; mid.confPara = 0.71; mid.confName = 0.71
        var del = PlanItem(); del.id = "3"; del.confPara = 0.99; del.confName = 0.99; del.action = "trash"
        plan.items = [hi, mid, del]
        let summary = gate.apply(to: plan)
        XCTAssertEqual(summary.autoAccepted, 1)
        XCTAssertEqual(plan.items[0].status, PlanItem.Status.accepted)
        XCTAssertEqual(plan.items[1].status, PlanItem.Status.pending)
        XCTAssertEqual(plan.items[2].status, PlanItem.Status.pending, "deletions must never auto-accept")
    }
}
