// Sends one regular file to the Trash and can bring it back. Used only when Trash was chosen for a single run.
import Foundation

enum Trash {
    static var folder: String? { ProcessInfo.processInfo.environment["NESTORA_TRASH_DIR"] }
    static func unique(_ folder: String, _ name: String) throws -> String {
        if !FS.lexists(folder + "/" + name) { return folder + "/" + name }
        var (stem, dot, ext) = name.rpart(".")
        if stem.isEmpty { (stem, dot, ext) = (name, false, "") }
        let now = stamp("HH.mm.ss")
        for n in 1..<10000 {
            let c = "\(folder)/\(stem) \(now)\(n == 1 ? "" : " \(n)")\(dot ? "." : "")\(ext)"
            if !FS.lexists(c) { return c }
        }
        throw NestoraError(.safety, "No free name in the Trash.")
    }
    private static func move(_ path: String, _ folder: String) throws -> String {
        try FS.mkdirs(folder)
        guard let a = FS.stat(folder), let b = FS.lstat(path), a.raw.dev == b.raw.dev else { throw NestoraError(.safety, "The Trash folder is on another volume.") }
        let dst = try unique(folder, path.baseName)
        try FS.rename(path, dst)
        return dst
    }
    /// Returns where the file went, or an empty string when macOS did not say.
    static func send(_ path: String, root: String) throws -> String {
        guard let s = FS.lstat(path), s.isFile else { throw NestoraError(.safety, "Only regular files go to the Trash.") }
        if let f = folder { return try move(path, f) }
        #if os(macOS)
        var out: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &out)
        if FS.lexists(path) { throw NestoraError(.safety, "The Trash reported success but the file is still in place.") }
        return out?.path ?? ""
        #else
        return try move(path, "\(root)/\(stateDir)/trash/\(stamp("yyyyMMdd-HHmmss"))")
        #endif
    }
    static func restore(_ location: String, _ dest: String) throws {
        guard FS.lexists(location) else { throw NestoraError(.missing, "No longer in the Trash.") }
        if FS.lexists(dest) { throw NestoraError(.safety, "occupied") }
        try FS.mkdirs(dest.parentRel)
        try FS.rename(location, dest)
    }
}
