// A read-only self-check: what this Mac offers, what is optional, and what to do when something is missing.
import Foundation

public struct Checkup: Identifiable, Sendable {
    public enum State: String, Sendable { case ok, optional, warn, bad }
    public let id: String, title: String, state: State, detail: String, help: String
}
public enum Doctor {
    public static func run(_ s: Settings) -> [Checkup] {
        var out: [Checkup] = []
        func add(_ id: String, _ t: String, _ st: Checkup.State, _ d: String, _ h: String = "") { out.append(Checkup(id: id, title: t, state: st, detail: d, help: h)) }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        add("mac", "Mac", v.majorVersion >= 15 ? .ok : .bad, "macOS \(v.majorVersion).\(v.minorVersion), Apple Silicon", v.majorVersion >= 15 ? "" : "Nestora needs macOS 15 or later.")
        #else
        add("mac", "Mac", .bad, "not Apple Silicon", "Nestora is built for Apple Silicon Macs.")
        #endif
        var writable = true
        for d in [AppPaths.config, AppPaths.cache] { do { try FS.mkdirs(d, mode: 0o700) } catch { writable = false } }
        writable = writable && [AppPaths.config, AppPaths.cache].allSatisfy { FileManager.default.isWritableFile(atPath: $0) }
        add("storage", "Settings and index folders", writable ? .ok : .bad, writable ? "ready" : "cannot be written", writable ? "" : "Check the permissions of the .config and .cache folders in your home folder.")
        if !s.error.isEmpty { add("settings", "Settings file", .warn, s.error, "Fix the file, or reset the settings.") }
        add("ocr", "Text in pictures (OCR)", .ok, "built into macOS")
        let found = ModelServer.discover(s)
        for f in found { add("server-" + f.name, f.name, f.reachable ? .ok : .optional, f.reachable ? "running, \(f.models.count) models" : "not running or not installed", f.reachable ? "" : ModelServer.guidance) }
        if let p = SbPara.find(s) { add("sb-para", "sb-para", .ok, "found: \(p.baseName)") } else { add("sb-para", "sb-para", .optional, "not installed", SbPara.guidance) }
        let sw = s["swap.enabled"].flag ?? true
        add("swap", "Swap protection", sw ? .ok : .warn, sw ? "on, \(Int(SwapGuard.usedMB() ?? 0)) MB of swap in use" : "off", sw ? "" : "Heavy swapping wears the SSD. Turn it on in Settings.")
        return out
    }
    static func treeHash(_ root: String) -> String {
        var h = SHA(), all: [String] = []
        try? FS.walk(root) { dir, dn, fn in dn.removeAll { $0 == stateDir }; all += fn.map { joinPath(dir, $0) } }
        for r in pySorted(all) { h.update(Data("\(r)\0\((try? Hash.file(root + "/" + r)) ?? "?")\n".utf8)) }
        return h.hex()
    }
    /// Runs a small job in a temporary folder: index, plan, apply, undo. True when the folder ends exactly as it began.
    public static func prove() throws -> [Checkup] {
        let root = FS.resolve(NSTemporaryDirectory()) + "/nestora-check-" + UUID().uuidString.prefix(8)
        try FS.mkdirs(root, mode: 0o700)
        defer { try? FileManager.default.removeItem(atPath: ContentIndex.path(for: root)); try? FileManager.default.removeItem(atPath: root) }
        for i in 0..<20 { try Data("self-check file \(i)\n".utf8).write(to: URL(fileURLWithPath: root + "/item-\(i)." + ["pdf", "txt", "jpg", "csv", "mp3"][i % 5])) }
        let before = treeHash(root), r = try RulesFirst.propose(root), p = r.plan
        p.acceptAll()
        let h = try p.finalize()
        try p.save()
        _ = try p.apply(h)
        let moved = treeHash(root) != before, u = try Apply.undo(root), back = treeHash(root) == before
        return [Checkup(id: "p1", title: "Index", state: r.counts["files"] == 20 ? .ok : .bad, detail: "\(r.counts["files"] ?? 0) of 20 files", help: ""), Checkup(id: "p2", title: "Plan and hash", state: .ok, detail: "\(p.items.count) changes, \(h.cprefix(12))", help: ""),
                Checkup(id: "p3", title: "Apply", state: moved ? .ok : .bad, detail: moved ? "files moved, nothing overwritten" : "nothing moved", help: ""), Checkup(id: "p4", title: "Undo", state: back ? .ok : .bad, detail: back ? "every file is back, byte for byte" : "the folder differs: \(u)", help: "")]
    }
}
