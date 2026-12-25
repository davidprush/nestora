// System follows the macOS appearance, and the theme choice is kept.
import XCTest
import SwiftUI
@testable import NestoraUI
@testable import NestoraCore

@MainActor final class ThemeTests: XCTestCase {
    var base = ""
    override func setUp() async throws { base = NSTemporaryDirectory() + "nestora-themeui-" + UUID().uuidString.prefix(8); try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(atPath: base) }

    func testSystemResolvesToDarkOrLightByTheMacOSAppearance() {
        XCTAssertEqual(Palette.resolve("system", systemDark: true).id, "dark")
        XCTAssertEqual(Palette.resolve("system", systemDark: false).id, "light")
        XCTAssertEqual(Palette.resolve("anything else", systemDark: true).id, "dark", "an unknown choice is treated as System")
        for dark in [true, false] { XCTAssertTrue(["dark", "light"].contains(Palette.resolve("system", systemDark: dark).id), "System never resolves to HUDdy or HUDdy Slate") }
        XCTAssertEqual(Palette.resolve("dark", systemDark: false).id, "dark"); XCTAssertEqual(Palette.resolve("light", systemDark: true).id, "light")
        XCTAssertEqual(Palette.resolve("huddy", systemDark: false).id, "huddy"); XCTAssertEqual(Palette.resolve("huddy-slate", systemDark: true).id, "huddy-slate")
        XCTAssertEqual(Palette.choices.map(\.id), ["system", "dark", "light", "huddy", "huddy-slate"])
    }
    func testTheApprovedColours() {
        XCTAssertEqual(Palette.dark.win, Color(.sRGB, red: 0x1e / 255.0, green: 0x1e / 255.0, blue: 0x1e / 255.0))
        XCTAssertEqual(Palette.dark.tx, Color(.sRGB, red: 0xf5 / 255.0, green: 0xf5 / 255.0, blue: 0xf7 / 255.0))
        XCTAssertEqual(Palette.dark.ac, Color(.sRGB, red: 0x0a / 255.0, green: 0x84 / 255.0, blue: 0xff / 255.0))
        XCTAssertEqual(Palette.light.win, Color(.sRGB, red: 0xf5 / 255.0, green: 0xf5 / 255.0, blue: 0xf7 / 255.0))
        XCTAssertEqual(Palette.light.tx, Color(.sRGB, red: 0x1d / 255.0, green: 0x1d / 255.0, blue: 0x1f / 255.0))
        XCTAssertEqual(Palette.light.ac, Color(.sRGB, red: 0x00 / 255.0, green: 0x7a / 255.0, blue: 0xff / 255.0))
        XCTAssertTrue(Palette.dark.mac && Palette.light.mac); XCTAssertFalse(Palette.huddy.mac || Palette.slate.mac)
    }
    func testTheChoiceIsKeptAndShownFromTheMacOSAppearance() {
        let p = base + "/settings.json"
        let m = AppModel(settings: Settings(path: p))
        XCTAssertEqual(m.themeChoice, "system", "System is the default")
        XCTAssertEqual(m.palette.id, Palette.systemIsDark ? "dark" : "light")
        for c in ["dark", "light", "huddy", "huddy-slate", "system"] {
            m.chooseTheme(c)
            let again = AppModel(settings: Settings(path: p))
            XCTAssertEqual(again.themeChoice, c)
            XCTAssertEqual(again.palette.id, Palette.resolve(c, systemDark: Palette.systemIsDark).id)
        }
    }
    func testTheBlurDoesNotDependOnTheFocus() {
        let v = Backdrop.blur()
        XCTAssertEqual(v.state, .active, "the desktop stays blurred through the window when another app has the focus")
        XCTAssertEqual(v.blendingMode, .behindWindow); XCTAssertEqual(v.material, .hudWindow)
        XCTAssertEqual(Palette.dark.veil, 0.45); XCTAssertEqual(Palette.light.veil, 0.42)
    }
    func testTheTabNamesInTheNewLooks() {
        XCTAssertEqual(Tab.allCases.map(\.title), ["Actions", "3D", "Graph", "Details", "Compare", "Dry run", "Strategies", "Insights", "Search", "Log", "Checks", "Naming", "Deep scan", "Settings"])
    }
}
