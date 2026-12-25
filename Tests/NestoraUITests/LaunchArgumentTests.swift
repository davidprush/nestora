// Which command-line argument is opened as a folder. The launch itself is checked by scripts/launch_check.sh.
import XCTest
@testable import NestoraUI
import NestoraCore

final class LaunchArgumentTests: XCTestCase {
    var base = ""
    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "nestora-launch-" + UUID().uuidString.prefix(8)
        try FileManager.default.createDirectory(atPath: base + "/Sample Archive", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: base + "/Other Folder", withIntermediateDirectories: true)
        try Data("made-up".utf8).write(to: URL(fileURLWithPath: base + "/plain.txt"))
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: base) }

    func testAnExistingFolderIsOpened() {
        XCTAssertEqual(LaunchArguments.existingFolder(in: [base + "/Sample Archive"], cwd: "/"), FS.resolve(base + "/Sample Archive"))
        XCTAssertEqual(LaunchArguments.existingFolder(in: ["Sample Archive"], cwd: base), FS.resolve(base + "/Sample Archive"), "a relative path is taken from the current folder")
        XCTAssertEqual(LaunchArguments.existingFolder(in: ["."], cwd: base + "/Sample Archive"), FS.resolve(base + "/Sample Archive"))
        let url = URL(fileURLWithPath: base + "/Sample Archive").absoluteString
        XCTAssertEqual(LaunchArguments.existingFolder(in: [url], cwd: "/"), FS.resolve(base + "/Sample Archive"), "a file URL is accepted")
    }
    func testAFileOrMissingPathOpensNoFolder() {
        XCTAssertNil(LaunchArguments.existingFolder(in: [base + "/plain.txt"], cwd: base))
        XCTAssertNil(LaunchArguments.existingFolder(in: [base + "/does-not-exist"], cwd: base))
        XCTAssertNil(LaunchArguments.existingFolder(in: [], cwd: base))
        XCTAssertNil(LaunchArguments.existingFolder(in: ["-psn_0_12345"], cwd: base))
    }
    func testTheFirstExistingFolderIsUsed() {
        XCTAssertEqual(LaunchArguments.existingFolder(in: [base + "/plain.txt", "-x", base + "/Other Folder", base + "/Sample Archive"], cwd: base), FS.resolve(base + "/Other Folder"))
    }
}
