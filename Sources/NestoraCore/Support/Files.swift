// File-system primitives: stat, sorted walks, renames that never overwrite, private writes, hashing.
import Foundation
import CSystem
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Glibc)
import Glibc
#endif

public struct NestoraError: Error, LocalizedError, CustomStringConvertible, Equatable {
    public enum Kind: String, Sendable {
        case invalid, safety, changed, locked, mismatch, missing, refused, model, approval, cancelled, swapStop
    }
    public let kind: Kind
    public let message: String
    public init(_ kind: Kind, _ message: String) { self.kind = kind; self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

public func describe(_ e: Error) -> String { (e as? NestoraError)?.message ?? e.localizedDescription }

public struct FileStat {
    public let raw: ns_stat
    public var mode: Int { Int(raw.mode) }
    public var size: Int { Int(raw.size) }
    public var mtimeNs: Int { Int(raw.mtime_ns) }
    public var isLink: Bool { raw.mode & 0o170000 == 0o120000 }
    public var isDir: Bool { raw.mode & 0o170000 == 0o040000 }
    public var isFile: Bool { raw.mode & 0o170000 == 0o100000 }
    public var mtime: Date { Date(timeIntervalSince1970: Double(mtimeNs) / 1e9) }
}

public enum FS {
    public static func lstat(_ path: String) -> FileStat? { var s = ns_stat(); return ns_stat_path(path, 0, &s) == 0 ? FileStat(raw: s) : nil }
    public static func stat(_ path: String) -> FileStat? { var s = ns_stat(); return ns_stat_path(path, 1, &s) == 0 ? FileStat(raw: s) : nil }
    public static func lexists(_ path: String) -> Bool { lstat(path) != nil }
    public static func exists(_ path: String) -> Bool { stat(path) != nil }
    public static func isDir(_ path: String) -> Bool { stat(path)?.isDir ?? false }
    public static func isFile(_ path: String) -> Bool { stat(path)?.isFile ?? false }
    public static func isLink(_ path: String) -> Bool { lstat(path)?.isLink ?? false }
    public static var home: String { ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory() }

    /// Absolute path with ~ expanded and symlinks resolved; parts that do not exist yet are kept.
    public static func resolve(_ path: String) -> String {
        var p = path
        if p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() }
        if !p.hasPrefix("/") { p = FileManager.default.currentDirectoryPath + "/" + p }
        var parts: [String] = []
        for c in p.split(separator: "/") where c != "." { if c == ".." { _ = parts.popLast() } else { parts.append(String(c)) } }
        var tail: [String] = []
        while true {
            let head = "/" + parts.joined(separator: "/")
            if let r = realpath(head, nil) {
                defer { free(r) }
                let base = String(cString: r)
                return tail.isEmpty ? base : (base == "/" ? "" : base) + "/" + tail.reversed().joined(separator: "/")
            }
            guard let l = parts.popLast() else { return p }
            tail.append(l)
        }
    }

    public struct Entry { public let name: String, isDir: Bool, isLink: Bool, isFile: Bool }
    /// Sorted by code point. nil when the folder cannot be read.
    public static func list(_ path: String) -> [Entry]? {
        guard let d = opendir(path) else { return nil }
        defer { closedir(d) }
        var names: [String] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: e.pointee.d_name)) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        names.sort(by: cpLess)
        return names.map { n in
            let p = path + "/" + n
            guard let l = lstat(p) else { return Entry(name: n, isDir: false, isLink: false, isFile: false) }
            if l.isLink { return Entry(name: n, isDir: stat(p)?.isDir ?? false, isLink: true, isFile: false) }
            return Entry(name: n, isDir: l.isDir, isLink: false, isFile: l.isFile)
        }
    }

    /// Top-down walk that never follows symlinks. visit may remove names from dirs to prune them.
    public static func walk(_ root: String, onError: ((String) -> Void)? = nil,
                            _ visit: (_ rel: String, _ dirs: inout [String], _ files: [String]) throws -> Void) rethrows {
        func go(_ rel: String) throws {
            guard let es = list(rel.isEmpty ? root : root + "/" + rel) else { onError?(rel); return }
            var dirs = es.filter(\.isDir).map(\.name)
            let links = Set(es.filter { $0.isDir && $0.isLink }.map(\.name))
            try visit(rel, &dirs, es.filter { !$0.isDir }.map(\.name))
            for d in dirs where !links.contains(d) { try go(rel.isEmpty ? d : rel + "/" + d) }
        }
        try go("")
    }

    public static func read(_ path: String, limit: Int) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        return (try? fh.read(upToCount: limit)) ?? Data()
    }
    public static func mkdirs(_ path: String, mode: Int = 0o755) throws {
        // Straight to the kernel: Foundation would rewrite accented names in another Unicode form.
        for p in path.pathPrefixes.map({ path.hasPrefix("/") ? "/" + $0 : $0 }) {
            if mkdir(p, mode_t(mode)) == 0 { continue }
            let e = errno
            if e == EEXIST || e == EISDIR || e == EROFS || e == EACCES || e == EPERM, isDir(p) { continue }
            throw NestoraError(.missing, "The folder \(p.baseName) could not be made: \(String(cString: strerror(e))).")
        }
    }
    /// Copies a file or folder with its dates, permissions and extended attributes. Never overwrites and never follows links.
    public static func copy(_ a: String, _ b: String) throws {
        #if canImport(Darwin)
        let flags = COPYFILE_ALL | COPYFILE_NOFOLLOW | COPYFILE_EXCL | (isDir(a) && !isLink(a) ? COPYFILE_RECURSIVE : 0)
        if lexists(b) { throw NestoraError(.safety, "Refusing to overwrite \(b.baseName).") }
        if copyfile(a, b, nil, copyfile_flags_t(flags)) != 0 { throw NestoraError(.missing, "\(a.baseName) could not be copied: \(String(cString: strerror(errno))).") }
        #else
        try FileManager.default.copyItem(atPath: a, toPath: b)
        #endif
    }
    /// The kernel refuses to replace an existing item, so a race can never overwrite a file.
    public static func rename(_ a: String, _ b: String) throws {
        var e = ns_rename_excl(a, b)
        if e == EINVAL || e == ENOTSUP || e == ENOSYS {        // file systems without exclusive rename
            if lexists(b), !sameItem(a, b) { e = EEXIST } else { e = Foundation.rename(a, b) == 0 ? 0 : errno }
        }
        if e == 0 { return }
        if e == EEXIST {
            if sameItem(a, b), a != b || !a.same(b), Foundation.rename(a, b) == 0 { return }   // case-only rename of one item
            throw NestoraError(.safety, "Refusing to overwrite \(b.baseName).")
        }
        throw NestoraError(.safety, "Could not move \(a.baseName): \(String(cString: strerror(e))).")
    }
    public static func sameItem(_ a: String, _ b: String) -> Bool {
        guard let x = lstat(a), let y = lstat(b) else { return false }
        return x.raw.dev == y.raw.dev && x.raw.ino == y.raw.ino
    }
    public static func chmod(_ path: String, _ mode: Int) { _ = Foundation.chmod(path, mode_t(mode)) }
    /// Written to a temporary file with private permissions, then swapped in.
    public static func writePrivate(_ path: String, _ text: String, mode: Int = 0o600) throws {
        try mkdirs(path.parentRel)
        let tmp = path + ".tmp"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, mode_t(mode))
        guard fd >= 0 else { throw NestoraError(.safety, "Could not write \(path.baseName): \(String(cString: strerror(errno))).") }
        let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        do { try fh.write(contentsOf: Data(text.utf8)) } catch { close(fd); unlink(tmp); throw error }
        fsync(fd)
        close(fd)
        if Foundation.rename(tmp, path) != 0 { throw NestoraError(.safety, "Could not write \(path.baseName).") }
    }
    public static func isEmptyDir(_ path: String) -> Bool { list(path)?.isEmpty ?? false }
    public static func text(_ path: String) -> String? { FileManager.default.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) } }
}

public struct SHA {
    #if canImport(CryptoKit)
    private var h = SHA256()
    public init() {}
    public mutating func update(_ d: Data) { h.update(data: d) }
    public mutating func hex() -> String { Hash.hex(h.finalize()) }
    #else
    private var h = ns_sha256()
    public init() { ns_sha256_init(&h) }
    public mutating func update(_ d: Data) { d.withUnsafeBytes { ns_sha256_update(&h, $0.bindMemory(to: UInt8.self).baseAddress, d.count) } }
    public mutating func hex() -> String { var o = [UInt8](repeating: 0, count: 32); ns_sha256_final(&h, &o); return Hash.hex(o) }
    #endif
}

public enum Hash {
    public static func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 {
        let h = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        for b in d { out.append(h[Int(b >> 4)]); out.append(h[Int(b & 15)]) }
        return String(decoding: out, as: UTF8.self)
    }
    public static func sha256(_ d: Data) -> String { var h = SHA(); h.update(d); return h.hex() }
    public static func sha256(_ s: String) -> String { sha256(Data(s.utf8)) }
    /// Streams the file in 1 MiB blocks.
    public static func file(_ path: String) throws -> String {
        guard let fh = FileHandle(forReadingAtPath: path) else { throw NestoraError(.missing, "Cannot read \(path.baseName).") }
        defer { try? fh.close() }
        var h = SHA()
        while true {
            let d = try fh.read(upToCount: 1 << 20) ?? Data()
            if d.isEmpty { return h.hex() }
            h.update(d)
        }
    }
}
