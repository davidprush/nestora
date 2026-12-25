// The write-ahead journal: every step is written to disk before it happens, so any apply can be reversed.
import Foundation

final class Journal {
    let path: String
    private let fh: FileHandle
    private var n = 0
    init(_ path: String) throws {
        self.path = path
        try FS.mkdirs(path.parentRel, mode: 0o700)
        if !FS.lexists(path) { FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let h = FileHandle(forWritingAtPath: path) else { throw NestoraError(.safety, "The undo journal could not be opened, so nothing was changed.") }
        fh = h
        h.seekToEndOfFile()
    }
    /// Throws when the line cannot be written; the step it describes must then not happen.
    func log(_ kind: String, _ e: JSON = [:]) throws {
        var e = e
        e["kind"] = .string(kind)
        try fh.write(contentsOf: Data((e.canonical + "\n").utf8))
        n += 1
        if ["header", "done", "failed", "cancelled", "delete"].contains(kind) || n % 100 == 0 { try fh.synchronize() }
    }
    func close() { try? fh.synchronize(); try? fh.close() }

    static func dir(_ root: String) -> String { "\(root)/\(stateDir)/journal" }
    private static func key(_ p: String) -> String {
        (p.baseName.split(separator: ".").first.map(String.init) ?? "").removingPrefix("journal-").removingSuffix("-copy")
    }
    public static func list(_ root: String) -> [String] {
        let d = dir(root)
        return (FS.list(d) ?? []).filter { $0.name.hasSuffix(".jsonl") }.map { d + "/" + $0.name }
            .sorted { key($0) == key($1) ? cpLess($0, $1) : cpLess(key($0), key($1)) }
    }
    static func newStamp(_ root: String) -> String {
        let t = Date(), micro = Int(t.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) * 1_000_000)
        let s = stamp("yyyyMMdd-HHmmss", t) + String(format: "-%06d", micro)
        if let last = list(root).map(key).max(by: cpLess), !cpLess(last, s) { return last + "1" }
        return s
    }
    /// Stops at the first damaged line: everything before it is trusted, a torn last line never is.
    static func entries(_ path: String) -> [JSON] {
        var out: [JSON] = []
        for line in (FS.text(path) ?? "").split(whereSeparator: \.isNewline) {
            guard let j = try? JSON.parse(String(line)) else { break }
            out.append(j)
        }
        return out
    }
}

public struct HistoryEntry: Identifiable, Sendable {
    public let id: String, time: String, mode: String, label: String, count: Int, undone: Bool, complete: Bool, dest: String
    public let moved: Int, trashed: Int, deleted: Int, skipped: Int
}
