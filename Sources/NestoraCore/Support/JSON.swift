// A small JSON value. Canonical output matches Python's json.dumps(sort_keys, separators=(",", ":"), ensure_ascii=False),
// which is what plan hashes are computed over.
import Foundation

public enum JSON: Equatable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSON]), object([String: JSON])

    public static func parse(_ d: Data) throws -> JSON {
        var p = Parser(b: [UInt8](d))
        p.ws()
        let v = try p.value(0)
        p.ws()
        if p.i != p.b.count { throw NestoraError(.invalid, "Unexpected text after the JSON value.") }
        return v
    }
    public static func parse(_ s: String) throws -> JSON { try parse(Data(s.utf8)) }
    public static func load(_ path: String) -> JSON? { FileManager.default.contents(atPath: path).flatMap { try? parse($0) } }

    private struct Parser {
        let b: [UInt8]
        var i = 0
        mutating func ws() { while i < b.count, b[i] == 32 || (b[i] >= 9 && b[i] <= 13) { i += 1 } }
        func bad(_ m: String = "Not valid JSON.") -> NestoraError { NestoraError(.invalid, m) }
        mutating func lit(_ s: String, _ v: JSON) throws -> JSON {
            let u = Array(s.utf8)
            guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { throw bad() }
            i += u.count
            return v
        }
        mutating func value(_ depth: Int) throws -> JSON {
            guard i < b.count, depth < 200 else { throw bad() }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var o: [String: JSON] = [:]
                ws()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
                while true {
                    ws()
                    guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw bad() }
                    let k = try string()
                    ws()
                    guard i < b.count, b[i] == UInt8(ascii: ":") else { throw bad() }
                    i += 1; ws()
                    o[k] = try value(depth + 1)
                    ws()
                    guard i < b.count else { throw bad() }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
                    throw bad()
                }
            case UInt8(ascii: "["):
                i += 1
                var a: [JSON] = []
                ws()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                while true {
                    ws()
                    a.append(try value(depth + 1))
                    ws()
                    guard i < b.count else { throw bad() }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                    throw bad()
                }
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): return try lit("true", .bool(true))
            case UInt8(ascii: "f"): return try lit("false", .bool(false))
            case UInt8(ascii: "n"): return try lit("null", .null)
            default:
                let s = i
                while i < b.count, "+-0123456789.eE".utf8.contains(b[i]) { i += 1 }
                let t = String(decoding: b[s..<i], as: UTF8.self)
                if let n = Int(t) { return .int(n) }
                if let d = Double(t) { return .double(d) }
                throw bad()
            }
        }
        mutating func string() throws -> String {
            i += 1
            var out: [UInt8] = []
            var hi: UInt32 = 0
            while i < b.count {
                let c = b[i]
                if c == UInt8(ascii: "\"") { i += 1; return String(decoding: out, as: UTF8.self) }
                if c != UInt8(ascii: "\\") { out.append(c); i += 1; continue }
                guard i + 1 < b.count else { break }
                let e = b[i + 1]
                i += 2
                switch e {
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "b"): out.append(8)
                case UInt8(ascii: "f"): out.append(12)
                case UInt8(ascii: "u"):
                    guard i + 4 <= b.count, let v = UInt32(String(decoding: b[i..<i + 4], as: UTF8.self), radix: 16) else { throw bad() }
                    i += 4
                    if v >= 0xD800 && v < 0xDC00 { hi = v; continue }
                    var u = v
                    if v >= 0xDC00 && v < 0xE000, hi != 0 { u = 0x10000 + ((hi - 0xD800) << 10) + (v - 0xDC00) }
                    hi = 0
                    out.append(contentsOf: String(Unicode.Scalar(u) ?? "\u{FFFD}").utf8)
                default: out.append(e)
                }
            }
            throw bad()
        }
    }

    public subscript(_ k: String) -> JSON {
        get { if case .object(let o) = self { return o[k] ?? .null }; return .null }
        set { var o = obj; o[k] = newValue; self = .object(o) }
    }
    public var str: String? { if case .string(let s) = self { return s }; return nil }
    public var text: String { str ?? "" }
    public var num: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        case .string(let s): return Double(s)
        default: return nil
        }
    }
    public var int: Int? { if case .int(let i) = self { return i }; return num.flatMap { abs($0) < 1e18 ? Int($0) : nil } }
    public var flag: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var arr: [JSON] { if case .array(let a) = self { return a }; return [] }
    public var obj: [String: JSON] { if case .object(let o) = self { return o }; return [:] }
    public var strings: [String] { arr.compactMap(\.str) }
    public var isNull: Bool { self == .null }
    public var isObject: Bool { if case .object = self { return true }; return false }
    public static func strs(_ a: [String]) -> JSON { .array(a.map { .string($0) }) }
    public static func counts(_ c: [String: Int]) -> JSON { .object(c.mapValues { .int($0) }) }

    static func quote(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        out.append("\"")
        for u in s.unicodeScalars {
            switch u {
            case "\"": out.append(contentsOf: "\\\"".unicodeScalars)
            case "\\": out.append(contentsOf: "\\\\".unicodeScalars)
            case "\n": out.append(contentsOf: "\\n".unicodeScalars)
            case "\r": out.append(contentsOf: "\\r".unicodeScalars)
            case "\t": out.append(contentsOf: "\\t".unicodeScalars)
            case "\u{8}": out.append(contentsOf: "\\b".unicodeScalars)
            case "\u{c}": out.append(contentsOf: "\\f".unicodeScalars)
            default:
                if u.value < 0x20 { out.append(contentsOf: String(format: "\\u%04x", u.value).unicodeScalars) } else { out.append(u) }
            }
        }
        out.append("\"")
        return String(out)
    }
    public var canonical: String { write(nil, 0) }
    public var pretty: String { write(1, 0) }
    func write(_ indent: Int?, _ level: Int) -> String {
        let nl = indent == nil ? "" : "\n" + String(repeating: " ", count: indent! * (level + 1))
        let end = indent == nil ? "" : "\n" + String(repeating: " ", count: indent! * level)
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .double(let d): return d.isFinite ? "\(d)" : "null"
        case .string(let s): return JSON.quote(s)
        case .array(let a):
            return a.isEmpty ? "[]" : "[" + a.map { nl + $0.write(indent, level + 1) }.joined(separator: ",") + end + "]"
        case .object(let o):
            if o.isEmpty { return "{}" }
            let colon = indent == nil ? ":" : ": "
            return "{" + o.keys.sorted(by: cpLess).map { nl + JSON.quote($0) + colon + o[$0]!.write(indent, level + 1) }.joined(separator: ",") + end + "}"
        }
    }
    /// The first {...} object inside a model's reply, tolerating code fences and prose around it.
    public static func extract(_ s: String) throws -> JSON {
        if let v = try? parse(s), v.isObject { return v }
        let b = Array(s.utf8)
        var start = 0
        while let i = b[start...].firstIndex(of: UInt8(ascii: "{")) {
            var p = Parser(b: b)
            p.i = i
            if let v = try? p.value(0), v.isObject { return v }
            start = i + 1
            if start >= b.count { break }
        }
        throw NestoraError(.model, "The model did not return valid JSON.")
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
                ExpressibleByFloatLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral {
    public init(stringLiteral v: String) { self = .string(v) }
    public init(integerLiteral v: Int) { self = .int(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(floatLiteral v: Double) { self = .double(v) }
    public init(dictionaryLiteral e: (String, JSON)...) { self = .object(Dictionary(e, uniquingKeysWith: { $1 })) }
    public init(arrayLiteral e: JSON...) { self = .array(e) }
}
