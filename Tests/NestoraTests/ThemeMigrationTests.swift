// The move to the System default theme, done once, and settings files that cannot be read.
import XCTest
@testable import NestoraCore

final class ThemeMigrationTests: XCTestCase {
    var base = ""
    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "nestora-theme-" + UUID().uuidString.prefix(8)
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: base) }
    func path(_ n: String) -> String { base + "/\(n)/settings.json" }
    /// A settings file as Nestora 1.0.0 wrote it, before the System default.
    func old(_ n: String, _ theme: String?) throws -> String {
        let p = path(n); try FileManager.default.createDirectory(atPath: p.parentRel, withIntermediateDirectories: true)
        var d: [String: Any] = ["swap": ["warn_mb": 256], "recent_folders": [["path": "/Sample/One", "note": "1 file", "when": "2026-01-02"]]]
        if let theme { d["theme"] = theme }
        try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: p))
        return p
    }
    func saved(_ p: String) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: p))) as! [String: Any] }

    func testAMissingFileStartsOnSystem() {
        let s = Settings(path: path("missing"))
        XCTAssertEqual(s["theme"].text, "system"); XCTAssertTrue(s.error.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("missing")), "opening Nestora does not write a settings file")
    }
    func testSavedHuddyAndSlateMoveToSystemOnce() throws {
        for theme in ["huddy", "huddy-slate"] {
            let p = try old(theme, theme)
            let s = Settings(path: p)
            XCTAssertEqual(s["theme"].text, "system", "saved \(theme) moves to System")
            XCTAssertEqual(try saved(p)["theme"] as? String, "system"); XCTAssertEqual(try saved(p)["theme_system_moved"] as? Bool, true)
            XCTAssertEqual(s["swap.warn_mb"].num, 256, "other settings are kept"); XCTAssertEqual(s["recent_folders"].arr.count, 1)
            XCTAssertEqual(Settings(path: p)["theme"].text, "system", "still System on the next launch")
        }
    }
    func testAnOldFileWithoutAThemeMovesToSystem() throws {
        let p = try old("notheme", nil)
        XCTAssertEqual(Settings(path: p)["theme"].text, "system", "before the update a file without a theme used HUDdy, so it moves to System")
    }
    func testALaterHuddyOrSlateChoiceStays() throws {
        for (first, later) in [("huddy", "huddy-slate"), ("huddy-slate", "huddy"), ("huddy", "huddy")] {
            let p = try old("later-\(first)-\(later)", first)
            XCTAssertEqual(Settings(path: p)["theme"].text, "system")
            Settings(path: p).set("theme", .string(later))   // the choice made in Settings after the update
            for launch in 1...3 { XCTAssertEqual(Settings(path: p)["theme"].text, later, "later choice \(later) stays on launch \(launch)") }
        }
    }
    func testSavedDarkLightAndSystemStayAsTheyWere() throws {
        for theme in ["dark", "light", "system"] {
            let p = try old("keep-" + theme, theme)
            XCTAssertEqual(Settings(path: p)["theme"].text, theme)
            XCTAssertEqual(Settings(path: p)["theme"].text, theme)
            XCTAssertEqual(try saved(p)["theme"] as? String, theme)
        }
    }
    func testAnUnreadableFileStaysByteForByteUnchanged() throws {
        let cases: [(String, Data)] = [("invalid", Data("{ not json, \"theme\": \"huddy\" ".utf8)), ("truncated", Data("{\"theme\": \"huddy-slate\", \"swap\": {".utf8)),
                                       ("array", Data("[\"huddy\"]".utf8)), ("binary", Data([0xff, 0xfe, 0x00, 0x80, 0x7b])), ("empty", Data())]
        for (n, bytes) in cases {
            let p = path(n); try FileManager.default.createDirectory(atPath: p.parentRel, withIntermediateDirectories: true)
            try bytes.write(to: URL(fileURLWithPath: p))
            let s = Settings(path: p)
            XCTAssertFalse(s.error.isEmpty, n); XCTAssertFalse(s.readable, n); XCTAssertEqual(s["theme"].text, "system", n)
            s.set("swap.warn_mb", 128.0); s.save(); s.addRecent("/Sample/Two")
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: p)), bytes, "\(n) settings file changed")
            _ = Settings(path: p)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: p)), bytes, "\(n) settings file changed on the next launch")
        }
    }
    func testAnUnreadableFileThatCannotBeOpenedStaysUnchanged() throws {
        guard getuid() != 0 else { throw XCTSkip("running as root, permissions are not enforced") }
        let p = path("noperm"), bytes = Data("{\"theme\": \"huddy\"}".utf8)
        try FileManager.default.createDirectory(atPath: p.parentRel, withIntermediateDirectories: true)
        try bytes.write(to: URL(fileURLWithPath: p))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: p)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p) }
        let s = Settings(path: p)
        XCTAssertFalse(s.readable); XCTAssertFalse(s.error.isEmpty)
        s.save()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: p)), bytes)
    }
    func testResetGoesBackToSystem() throws {
        let p = try old("reset", "huddy-slate"); let s = Settings(path: p)
        s.set("theme", "huddy"); s.reset()
        XCTAssertEqual(Settings(path: p)["theme"].text, "system")
    }
}
