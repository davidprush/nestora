// Regular expressions. Patterns are written in Python syntax so the rules read the same as Dirlume's.
import Foundation

public struct RxMatch {
    let text: NSString
    let result: NSTextCheckingResult
    public var start: Int { result.range.location }
    public var end: Int { result.range.location + result.range.length }
    public var string: String { text.substring(with: result.range) }
    public subscript(_ i: Int) -> String? {
        let r = result.range(at: i)
        return r.location == NSNotFound ? nil : text.substring(with: r)
    }
    public subscript(_ name: String) -> String? {
        let r = result.range(withName: name)
        return r.location == NSNotFound ? nil : text.substring(with: r)
    }
    func start(_ name: String) -> Int { result.range(withName: name).location }
}

public final class Rx: @unchecked Sendable {
    let re: NSRegularExpression
    public static let i: NSRegularExpression.Options = [.caseInsensitive]
    public init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        do { re = try NSRegularExpression(pattern: Rx.translate(pattern), options: options) } catch {
            fatalError("Bad built-in pattern: \(pattern)")
        }
    }
    public init(checked pattern: String, _ options: NSRegularExpression.Options = []) throws {
        do { re = try NSRegularExpression(pattern: Rx.translate(pattern), options: options) } catch { throw NestoraError(.invalid, "The pattern '\(pattern)' is not valid.") }
    }
    static func translate(_ p: String) -> String {
        var out = p.replacingOccurrences(of: "(?P<", with: "(?<")
        while let r = out.range(of: "(?P="), let close = out.range(of: ")", range: r.upperBound..<out.endIndex) {
            let name = String(out[r.upperBound..<close.lowerBound])
            out.replaceSubrange(r.lowerBound..<close.upperBound, with: "\\k<\(name)>")
        }
        // Python's word characters are letters, numbers and "_"; the system engine would also count combining marks.
        var r = "", escaped = false
        for c in out {
            if escaped { escaped = false; r += c == "w" ? #"[\p{L}\p{N}_]"# : c == "W" ? #"[^\p{L}\p{N}_]"# : c == "s" ? #"[\s\x0b\x1c-\x1f\x85]"# : "\\" + String(c) }
            else if c == "\\" { escaped = true } else { r.append(c) }
        }
        return r + (escaped ? "\\" : "")
    }
    private func full(_ s: String) -> NSRange { NSRange(location: 0, length: s.utf16.count) }
    public func search(_ s: String) -> RxMatch? {
        re.firstMatch(in: s, range: full(s)).map { RxMatch(text: s as NSString, result: $0) }
    }
    public func match(_ s: String) -> RxMatch? {
        re.firstMatch(in: s, options: .anchored, range: full(s)).map { RxMatch(text: s as NSString, result: $0) }
    }
    public func all(_ s: String) -> [RxMatch] {
        let ns = s as NSString
        return re.matches(in: s, range: full(s)).map { RxMatch(text: ns, result: $0) }
    }
    public func test(_ s: String) -> Bool { re.firstMatch(in: s, range: full(s)) != nil }
    /// Replace every match with literal text.
    public func sub(_ s: String, _ with: String) -> String { sub(s) { _ in with } }
    public func sub(_ s: String, _ f: (RxMatch) -> String) -> String {
        let ms = all(s)
        if ms.isEmpty { return s }
        let ns = s as NSString
        var out = "", last = 0
        for m in ms {
            out += ns.substring(with: NSRange(location: last, length: m.start - last)) + f(m)
            last = m.end
        }
        return out + ns.substring(from: last)
    }
    public func split(_ s: String) -> [String] {
        let ns = s as NSString
        var out: [String] = [], last = 0
        for m in all(s) { out.append(ns.substring(with: NSRange(location: last, length: m.start - last))); last = m.end }
        out.append(ns.substring(from: last))
        return out
    }
    public static func escape(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
}

private let globLock = NSLock()
nonisolated(unsafe) private var globCache: [String: Rx] = [:]

/// Shell-style match (*, ?, [set]), case sensitive.
public func globMatch(_ name: String, _ pattern: String) -> Bool {
    if !pattern.contains(where: { "*?[".contains($0) }) { return name == pattern }
    globLock.lock(); defer { globLock.unlock() }
    if let r = globCache[pattern] { return r.match(name) != nil }
    var out = "^", i = pattern.startIndex
    while i < pattern.endIndex {
        let c = pattern[i]
        i = pattern.index(after: i)
        if c == "*" { out += "[\\s\\S]*" } else if c == "?" { out += "[\\s\\S]" } else if c == "[",
            let close = pattern[i...].dropFirst().firstIndex(of: "]") {
            var body = String(pattern[i..<close]).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[")
            if body.hasPrefix("!") { body = "^" + body.dropFirst() } else if body.hasPrefix("^") { body = "\\" + body }
            out += "[" + body + "]"
            i = pattern.index(after: close)
        } else { out += Rx.escape(String(c)) }
    }
    let rx = (try? Rx(checked: out + "\\z")) ?? Rx("^\\b\\B$")
    globCache[pattern] = rx
    return rx.match(name) != nil
}
