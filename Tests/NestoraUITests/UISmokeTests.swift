// Draws every consolidated 2.0.0 tab in Dark and Light 2x Retina using real AppKit NSHostingView + NSWindow.
import XCTest
import SwiftUI
import AppKit
@testable import NestoraUI
@testable import NestoraCore

@MainActor final class WindowTests: XCTestCase {
    nonisolated(unsafe) static var base = ""
    override class func setUp() {
        base = NSTemporaryDirectory() + "nestora-ui-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        setenv("XDG_CONFIG_HOME", base + "/config", 1)
        setenv("XDG_CACHE_HOME", base + "/cache", 1)
        setenv("NESTORA_INDEX", base + "/index", 1)
        setenv("PATH", "/usr/bin:/bin", 1)
        _ = NSApplication.shared
    }
    override class func tearDown() { try? FileManager.default.removeItem(atPath: base) }

    func wait(_ m: AppModel, _ s: Double = 120) {
        let end = Date().addingTimeInterval(s)
        while !m.idle, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(m.idle, "background task did not finish")
    }

    func model(_ name: String = "demo") throws -> AppModel {
        let dir = WindowTests.base + "/" + name
        let s = Settings(path: dir + "/settings.json")
        s.set("llm.rules_only", true)
        let m = AppModel(settings: s)
        m.stand = ("11 of 16 GB free", 0)
        m.fixedNow = Date(timeIntervalSince1970: 1_767_225_600)
        m.openFolder(try DemoTree.makeSample(dir + "/Sample Archive"))
        wait(m)
        XCTAssertNil(m.message.map { $0.title + ": " + $0.text })
        return m
    }

    func picture(_ m: AppModel, _ name: String, _ size: CGSize = CGSize(width: 1440, height: 900)) throws -> NSBitmapImageRep {
        let v = NSHostingView(rootView: RootView(m, lights: true).frame(width: size.width, height: size.height))
        let win = NSWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: m.palette.id == "light" ? .aqua : .darkAqua)
        win.contentView = v
        v.frame.size = size
        v.layoutSubtreeIfNeeded()
        for _ in 0..<4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            v.layoutSubtreeIfNeeded()
        }
        let r = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        r.size = size
        v.cacheDisplay(in: v.bounds, to: r)
        if let out = ProcessInfo.processInfo.environment["NESTORA_PICTURES"] {
            try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        win.orderOut(nil)
        return r
    }

    func drawn(_ r: NSBitmapImageRep, _ name: String) {
        for (i, box) in [(0.2, 0.2, 0.6, 0.9), (0.6, 0.2, 1.0, 0.9), (0.0, 0.0, 1.0, 0.12), (0.0, 0.95, 1.0, 1.0)].enumerated() {
            var seen = Set<Int>()
            for y in stride(from: Int(box.1 * Double(r.pixelsHigh)), to: Int(box.3 * Double(r.pixelsHigh)), by: 6) {
                for x in stride(from: Int(box.0 * Double(r.pixelsWide)), to: Int(box.2 * Double(r.pixelsWide)), by: 6) {
                    if let c = r.colorAt(x: x, y: y) {
                        seen.insert(Int(c.redComponent * 31) << 10 | Int(c.greenComponent * 31) << 5 | Int(c.blueComponent * 31))
                    }
                }
            }
            XCTAssertGreaterThan(seen.count, 5, "\(name) region \(i) looks empty")
        }
    }

    func testEveryTabDrawsInDarkAndLight() throws {
        let m = try model("tabs")
        m.rank(model: false); wait(m)
        m.generate(); wait(m)
        m.open = ["", "Documents", "Photos", "Projects"]
        for theme in [Palette.dark, Palette.light] {
            m.palette = theme
            for (idx, t) in Tab.allCases.enumerated() {
                m.selectTab(t, sub: 0)
                if t == .explore { m.showProposal = true; m.graphShows = m.snap.chosen ?? "current" } else { m.showProposal = false }
                let fname = String(format: "v2.0.0-%@-%02d-%@", theme.id, idx + 1, t.rawValue.lowercased())
                drawn(try picture(m, fname), fname)
            }
        }
    }

    func testSmallestWindowStillDraws() throws {
        let m = try model("small")
        m.rank(model: false); wait(m)
        m.generate(); wait(m)
        XCTAssertEqual(m.snap.proposals.count, 4, "Compare is shown with proposals in it")
        for t in Tab.allCases {
            m.selectTab(t, sub: 0)
            m.showProposal = (t == .explore)
            m.graphShows = m.showProposal ? (m.snap.chosen ?? "current") : "current"
            drawn(try picture(m, "small-\(t.rawValue)", CGSize(width: 1240, height: 760)), t.rawValue)
        }
    }
}
