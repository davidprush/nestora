// Text helpers that behave like the Python string methods Dirlume relies on (lengths are code points).
import Foundation

public extension String {
    var clen: Int { unicodeScalars.count }
    init(scalars s: some Sequence<Unicode.Scalar>) { var v = String.UnicodeScalarView(); v.append(contentsOf: s); self = String(v) }
    func cprefix(_ n: Int) -> String { utf8.count <= n ? self : String(scalars: unicodeScalars.prefix(max(0, n))) }
    func cdrop(_ n: Int) -> String { String(scalars: unicodeScalars.dropFirst(max(0, n))) }
    func strip(_ chars: String) -> String { rstrip(chars).lstrip(chars) }
    func lstrip(_ chars: String) -> String {
        let set = Set(chars.unicodeScalars)
        guard let f = unicodeScalars.first, set.contains(f) else { return self }
        return String(scalars: unicodeScalars.drop(while: { set.contains($0) }))
    }
    func rstrip(_ chars: String) -> String {
        let set = Set(chars.unicodeScalars)
        guard let l = unicodeScalars.last, set.contains(l) else { return self }
        var a = Array(unicodeScalars)
        while let l = a.last, set.contains(l) { a.removeLast() }
        return String(scalars: a)
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Runs of whitespace become one space.
    var compacted: String { unicodeScalars.split { $0.properties.isWhitespace || 0x1c...0x1f ~= $0.value }.map { String(scalars: $0) }.joined(separator: " ") }
    /// (head, tail) around the last separator; head is "" when there is none.
    func rpart(_ sep: Character) -> (head: String, found: Bool, tail: String) {
        guard let i = lastIndex(of: sep) else { return ("", false, self) }
        return (String(self[..<i]), true, String(self[index(after: i)...]))
    }
    var parentRel: String { rpart("/").head }
    var baseName: String { rpart("/").tail }
    var isDigits: Bool { !isEmpty && unicodeScalars.allSatisfy { $0.properties.generalCategory == .decimalNumber } }
    /// Python str.title()
    var pyTitle: String {
        var out = "", prev = false
        for ch in self {
            if ch.isLetter { out += prev ? ch.lowercased() : ch.uppercased(); prev = true } else { out.append(ch); prev = false }
        }
        return out
    }
    var upperFirst: String { isEmpty ? self : String(first!).uppercased() + dropFirst() }
    func removingSuffix(_ s: String) -> String { !s.isEmpty && hasSuffix(s) ? String(dropLast(s.count)) : self }
    func removingPrefix(_ s: String) -> String { !s.isEmpty && hasPrefix(s) ? String(dropFirst(s.count)) : self }
    /// Byte-for-byte equality (Swift's == treats composed and decomposed accents as equal).
    func same(_ o: String) -> Bool { utf8.elementsEqual(o.utf8) }
    /// True when this relative path is the folder itself or anything below it.
    func isUnder(_ dir: String) -> Bool { self == dir || hasPrefix(dir + "/") }
    /// Every ancestor, outermost first, with the path itself last.
    var pathPrefixes: [String] {
        var out: [String] = [], cur = ""
        for p in split(separator: "/") { cur = cur.isEmpty ? String(p) : cur + "/" + p; out.append(cur) }
        return out
    }
}

/// Code-point order, the order Python sorts strings in.
public func cpLess(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }
public func pySorted<S: Sequence>(_ s: S) -> [String] where S.Element == String { s.sorted(by: cpLess) }
public func joinPath(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: "/") }
public func fixed(_ x: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", x) }
public func pyRound(_ x: Double, _ digits: Int) -> Double { Double(fixed(x, digits)) ?? x }
/// Python's {:g}
public func general(_ x: Double) -> String { String(format: "%g", x) }

public func stamp(_ format: String = "yyyy-MM-dd HH:mm:ss", _ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f.string(from: date)
}

public func formatBytes(_ size: Int) -> String {
    var n = Double(size)
    for unit in ["B", "KB", "MB", "GB", "TB"] {
        if n < 1024 || unit == "TB" { return unit == "B" ? "\(Int(n)) B" : fixed(n, 1) + " " + unit }
        n /= 1024
    }
    return "\(size) B"
}

/// Keeps the order in which keys were first counted, as Python's Counter does.
public struct Counter {
    public private(set) var keys: [String] = []
    public private(set) var counts: [String: Int] = [:]
    public init() {}
    public init<S: Sequence>(_ s: S) where S.Element == String { for x in s { add(x) } }
    public mutating func add(_ k: String, _ n: Int = 1) { if counts[k] == nil { keys.append(k) }; counts[k, default: 0] += n }
    public subscript(_ k: String) -> Int { counts[k] ?? 0 }
    public var mostCommon: [(String, Int)] {
        keys.enumerated().map { ($0.offset, $0.element, counts[$0.element]!) }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map { ($0.1, $0.2) }
    }
    public var total: Int { counts.values.reduce(0, +) }
    public var isEmpty: Bool { keys.isEmpty }
}
