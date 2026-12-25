// Reads Office files (zip + XML) without any outside library.
import Foundation
import CSystem

struct ZipFile {
    private let d: Data
    private var entries: [String: (offset: Int, comp: Int, size: Int, method: Int)] = [:]
    private static func u16(_ d: Data, _ i: Int) -> Int { i + 1 < d.count ? Int(d[i]) | Int(d[i + 1]) << 8 : 0 }
    private static func u32(_ d: Data, _ i: Int) -> Int { u16(d, i) | u16(d, i + 2) << 16 }
    init?(_ path: String) {
        guard let data = FileManager.default.contents(atPath: path), data.count > 22 else { return nil }
        d = data
        var i = data.count - 22, end = -1
        while i >= max(0, data.count - 66000) { if Self.u32(data, i) == 0x06054b50 { end = i; break }; i -= 1 }
        if end < 0 { return nil }
        var p = Self.u32(data, end + 16)
        for _ in 0..<Self.u16(data, end + 10) {
            guard Self.u32(data, p) == 0x02014b50 else { break }
            let n = Self.u16(data, p + 28), x = Self.u16(data, p + 30), c = Self.u16(data, p + 32)
            guard p + 46 + n <= data.count else { break }
            let name = String(decoding: data[(p + 46)..<(p + 46 + n)], as: UTF8.self)
            entries[name] = (Self.u32(data, p + 42), Self.u32(data, p + 20), Self.u32(data, p + 24), Self.u16(data, p + 10))
            p += 46 + n + x + c
        }
    }
    var names: [String] { pySorted(entries.keys) }
    /// Entries are capped at 32 MB unpacked, so a hostile archive cannot fill memory.
    func read(_ name: String) -> Data? {
        guard let e = entries[name], Self.u32(d, e.offset) == 0x04034b50 else { return nil }
        let start = e.offset + 30 + Self.u16(d, e.offset + 26) + Self.u16(d, e.offset + 28)
        guard start + e.comp <= d.count, e.size <= 32 << 20 else { return nil }
        let body = d.subdata(in: start..<(start + e.comp))
        if e.method == 0 { return body }
        if e.method != 8 || e.size == 0 { return e.size == 0 ? Data() : nil }
        var out = [UInt8](repeating: 0, count: e.size)
        let n = body.withUnsafeBytes { ns_inflate($0.bindMemory(to: UInt8.self).baseAddress, body.count, &out, e.size) }
        return n < 0 ? nil : Data(out.prefix(Int(n)))
    }
    func text(_ name: String) -> String? { read(name).map { String(decoding: $0, as: UTF8.self) } }
}

/// A forgiving XML event reader: enough for the flat, machine-written XML inside Office files.
enum XMLScan {
    enum Event { case start(String, [String: String], selfClosing: Bool), end(String), text(String) }
    static func unescape(_ s: String) -> String {
        if !s.contains("&") { return s }
        return Rx(#"&(#x?[0-9A-Fa-f]+|\w+);"#).sub(s) { m in
            let k = m[1]!
            if k.hasPrefix("#x") { return UInt32(k.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? "" }
            if k.hasPrefix("#") { return UInt32(k.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) } ?? "" }
            return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'"][k] ?? m.string
        }
    }
    private static let attr = Rx(#"([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    /// The handler returns false to stop early.
    static func parse(_ s: String, _ f: (Event) -> Bool) {
        let b = Array(s.utf8)
        var i = 0
        while i < b.count {
            if b[i] != UInt8(ascii: "<") {
                let j = b[i...].firstIndex(of: UInt8(ascii: "<")) ?? b.count
                if !f(.text(unescape(String(decoding: b[i..<j], as: UTF8.self)))) { return }
                i = j; continue
            }
            guard let j = b[i...].firstIndex(of: UInt8(ascii: ">")) else { return }
            let tag = String(decoding: b[(i + 1)..<j], as: UTF8.self)
            i = j + 1
            if tag.hasPrefix("?") || tag.hasPrefix("!") { continue }
            if tag.hasPrefix("/") { if !f(.end(String(tag.dropFirst()).trimmed)) { return }; continue }
            let closed = tag.hasSuffix("/")
            let name = String(tag.prefix { !$0.isWhitespace && $0 != "/" })
            var at: [String: String] = [:]
            if tag.count > name.count + 1 { for m in attr.all(tag) { at[m[1]!] = unescape(m[2] ?? m[3] ?? "") } }
            if !f(.start(name, at, selfClosing: closed)) { return }
        }
    }
    static func local(_ n: String) -> String { n.rpart(":").tail }
}
