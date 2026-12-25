import Foundation

struct UsageError: Error { let text: String }
/// Splits a command line into plain words, switches and options that take a value.
struct Arguments {
    var words: [String] = []
    private var values: [String: [String]] = [:], switches = Set<String>()
    init(_ a: [String], valued: Set<String>, plain: Set<String>) throws {
        var i = 0
        while i < a.count {
            var x = a[i]
            i += 1
            if x == "-y" { x = "--yes" }
            guard x.hasPrefix("--"), x.count > 2 else { words.append(x); continue }
            var k = String(x.dropFirst(2)), v: String?
            if let e = k.firstIndex(of: "=") { v = String(k[k.index(after: e)...]); k = String(k[..<e]) }
            if valued.contains(k) {
                if v == nil { if i < a.count { v = a[i]; i += 1 } else { throw UsageError(text: "--\(k) needs a value.") } }
                values[k, default: []].append(v!)
            } else if plain.contains(k), v == nil { switches.insert(k) } else { throw UsageError(text: "Unknown option --\(k). Try: nestoractl help") }
        }
    }
    func on(_ k: String) -> Bool { switches.contains(k) }
    subscript(_ k: String) -> String? { values[k]?.last }
    func all(_ k: String) -> [String] { values[k] ?? [] }
    func int(_ k: String) throws -> Int? { guard let v = self[k] else { return nil }; guard let n = Int(v) else { throw UsageError(text: "--\(k) needs a whole number.") }; return n }
    func num(_ k: String) throws -> Double? { guard let v = self[k] else { return nil }; guard let n = Double(v) else { throw UsageError(text: "--\(k) needs a number.") }; return n }
    func word(_ i: Int, _ what: String) throws -> String { guard i < words.count else { throw UsageError(text: "Missing: \(what). Try: nestoractl help") }; return words[i] }
}
