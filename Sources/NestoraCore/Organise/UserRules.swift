// Your own rules: simple conditions and actions, checked before any strategy. They only shape proposals.
import Foundation

public struct UserRule: Equatable, Identifiable {
    public static let fields = ["name", "ext", "path", "size", "age_days", "content", "kind", "tag", "date", "topic", "project"]
    public static let ops = ["is", "is_not", "in", "contains", "not_contains", "startswith", "endswith", "matches", "glob", "gt", "lt", "ge", "le"]
    public static let actionTypes = ["move", "rename", "tag", "ignore"]
    public struct Condition: Equatable { public var field: String, op: String, value: JSON
        public init(field: String, op: String, value: JSON) { self.field = field; self.op = op; self.value = value } }
    public struct Action: Equatable { public var type: String, to = "", template = "", value = ""
        public init(type: String, to: String = "", template: String = "", value: String = "") { self.type = type; self.to = to; self.template = template; self.value = value } }
    public var name: String, conditions: [Condition], actions: [Action], any = false, stop = true, enabled = true
    public var id: String { name }
    public init(name: String, conditions: [Condition], actions: [Action], any: Bool = false, stop: Bool = true, enabled: Bool = true) {
        self.name = name; self.conditions = conditions; self.actions = actions; self.any = any; self.stop = stop; self.enabled = enabled
    }
    public init(json d: JSON) throws {
        func s(_ j: JSON) -> String { j.str ?? (j.isNull ? "" : j.canonical) }
        name = d["name"].str ?? "rule"
        conditions = d["conditions"].arr.map { Condition(field: $0["field"].text, op: $0["op"].text, value: $0["value"]) }
        actions = d["actions"].arr.map { Action(type: $0["type"].text, to: $0["to"].text, template: $0["template"].text, value: s($0["value"])) }
        any = d["match"].text == "any"; stop = d["stop"].flag ?? true; enabled = d["enabled"].flag ?? true
        try validate()
    }
    public var json: JSON {
        ["name": .string(name), "match": any ? "any" : "all", "stop": .bool(stop), "enabled": .bool(enabled),
         "conditions": .array(conditions.map { ["field": .string($0.field), "op": .string($0.op), "value": $0.value] }),
         "actions": .array(actions.map { ["type": .string($0.type), "to": .string($0.to), "template": .string($0.template), "value": .string($0.value)] })]
    }
    static func text(_ j: JSON) -> String { j.str ?? (j.isNull ? "" : j.canonical) }
    public func validate() throws {
        func no(_ m: String) -> NestoraError { NestoraError(.invalid, m) }
        if actions.isEmpty { throw no("Rule '\(name)' has no actions.") }
        for c in conditions {
            if !UserRule.fields.contains(c.field) { throw no("Unknown field '\(c.field)'. Use \(UserRule.fields.joined(separator: ", ")).") }
            if !UserRule.ops.contains(c.op) { throw no("Unknown operator '\(c.op)'. Use \(UserRule.ops.joined(separator: ", ")).") }
            if c.op == "matches" { _ = try Rx(checked: UserRule.text(c.value), Rx.i) }
            if c.field == "size", ["gt", "lt", "ge", "le"].contains(c.op) { _ = try UserRule.size(c.value) }
        }
        for a in actions {
            if !UserRule.actionTypes.contains(a.type) { throw no("Unknown action '\(a.type)'. Use \(UserRule.actionTypes.joined(separator: ", ")).") }
            if a.type == "move", a.to.isEmpty || a.to.hasPrefix("/") || a.to.split(separator: "/").contains("..") { throw no("'move' needs a folder inside the chosen folder.") }
            if a.type == "rename", a.template.isEmpty { throw no("'rename' needs a template, for example {name}-{date}.") }
        }
    }
    private static let sizeRx = Rx(#"^\s*([\d.]+)\s*([kmgt]?i?b?)\s*$"#, Rx.i)
    static func size(_ v: JSON) throws -> Double {
        if case .string(let s) = v {
            guard let m = sizeRx.search(s), let n = Double(m[1]!) else { throw NestoraError(.invalid, "'\(s)' is not a size. Use for example 500KB, 2MB or 1.5GB.") }
            return n * (["k": 1024, "m": 1048576, "g": 1073741824, "t": 1099511627776][m[2]!.lowercased().cprefix(1)] ?? 1)
        }
        guard let n = v.num else { throw NestoraError(.invalid, "Not a size.") }
        return n
    }
    static func test(_ c: Condition, _ f: FileNode, _ fa: Facts?, _ now: Double) -> Bool {
        let want = c.value, order = ["gt", "lt", "ge", "le"].contains(c.op)
        func compare(_ a: Double, _ b: Double) -> Bool { switch c.op { case "gt": return a > b; case "lt": return a < b; case "ge": return a >= b; default: return a <= b } }
        var v = ""
        switch c.field {
        case "tag":
            let have = Set((fa?.tags ?? []).map { $0.lowercased() }), w = want.arr.isEmpty ? [text(want).lowercased()] : want.arr.map { text($0).lowercased() }
            let hit = w.contains { have.contains($0) }
            return c.op == "is_not" || c.op == "not_contains" ? !hit : hit
        case "size":
            if order { return compare(Double(f.size), (try? size(want)) ?? 0) }
            v = String(f.size)
        case "age_days":
            let d = (now - (f.mtimeNs == 0 ? now : Double(f.mtimeNs) / 1e9)) / 86400
            if order { return compare(d, want.num ?? 0) }
            v = "\(d)"
        case "name": v = f.name
        case "ext": v = f.ext
        case "path": v = f.rel
        case "content": v = f.excerpt
        case "kind": v = fa?.kind ?? ""
        case "date": v = fa?.date ?? ""
        case "topic": v = fa?.topic ?? ""
        case "project": v = fa?.project ?? ""
        default: break
        }
        let w = text(want)
        if order {
            if let a = Double(v), let b = Double(w) { return compare(a, b) }
            switch c.op { case "gt": return cpLess(w, v); case "lt": return cpLess(v, w); case "ge": return !cpLess(v, w); default: return !cpLess(w, v) }
        }
        let s = v.lowercased(), dot = c.field == "ext"
        if c.op == "in" { return (want.arr.isEmpty ? w.split(separator: ",").map(String.init) : want.arr.map(text)).contains { s == (dot ? $0.lowercased().lstrip(".") : $0.lowercased()) } }
        let wv = dot ? w.lowercased().lstrip(".") : w.lowercased()
        switch c.op {
        case "is": return s == wv
        case "is_not": return s != wv
        case "contains": return wv.isEmpty || s.contains(wv)
        case "not_contains": return !(wv.isEmpty || s.contains(wv))
        case "startswith": return wv.isEmpty || s.hasPrefix(wv)
        case "endswith": return wv.isEmpty || s.hasSuffix(wv)
        case "matches": return (try? Rx(checked: w, Rx.i))?.test(v) ?? false
        case "glob": return globMatch(s, wv)
        default: return false
        }
    }
    func matches(_ f: FileNode, _ fa: Facts?, _ now: Double) -> Bool {
        if !enabled { return false }
        if conditions.isEmpty { return true }
        return any ? conditions.contains { UserRule.test($0, f, fa, now) } : conditions.allSatisfy { UserRule.test($0, f, fa, now) }
    }
    struct Outcome { var folder: [String]?, template = "", tags: [String] = [], ignore = false, rules: [String] = [] }
    private static let token = Rx(#"\{(\w+)\}"#)
    static func evaluate(_ rules: [UserRule], _ f: FileNode, _ fa: Facts?, now: Double = Date().timeIntervalSince1970) -> Outcome {
        var o = Outcome()
        for r in rules where r.matches(f, fa, now) {
            o.rules.append(r.name)
            for a in r.actions {
                switch a.type {
                case "move" where o.folder == nil:
                    let d = fa.map(\.date).flatMap { $0.isEmpty ? nil : $0 } ?? f.mtime, m = d.cdrop(5).cprefix(2)
                    let v = ["year": d.cprefix(4), "month": m.isEmpty ? "00" : m, "date": d, "ext": f.ext.isEmpty ? "no-ext" : f.ext, "kind": fa?.kind ?? "", "topic": fa?.topic ?? "", "project": fa?.project ?? "", "para": fa?.para ?? ""]
                    o.folder = token.sub(a.to) { v[$0[1]!] ?? $0.string }.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }
                case "rename" where o.template.isEmpty: o.template = a.template
                case "tag" where !a.value.isEmpty && !o.tags.contains(a.value): o.tags.append(a.value)
                case "ignore": o.ignore = true
                default: break
                }
            }
            if r.stop { break }
        }
        return o
    }
    public static let examples: JSON = [
        ["name": "Installers to Software", "conditions": [["field": "ext", "op": "in", "value": ["dmg", "pkg", "exe", "msi", "deb"]]], "actions": [["type": "move", "to": "Software/Installers"], ["type": "tag", "value": "installer"]]],
        ["name": "Invoices by year", "match": "any", "conditions": [["field": "name", "op": "contains", "value": "invoice"], ["field": "content", "op": "contains", "value": "invoice number"]],
         "actions": [["type": "move", "to": "Finance/Invoices/{year}"], ["type": "rename", "template": "{name}-{date}"], ["type": "tag", "value": "invoice"]]],
        ["name": "Big videos", "conditions": [["field": "kind", "op": "is", "value": "Video"], ["field": "size", "op": "gt", "value": "500MB"]], "actions": [["type": "tag", "value": "large"]], "stop": false],
    ]
}
