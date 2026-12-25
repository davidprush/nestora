// Optional help from a local model: better facts per file, plain-word names, folder names and tidy titles.
import Foundation

enum Assistant {
    static let system = """
    You are a careful file librarian. For each file decide:
    - topic: a short meaningful folder name (1-3 words). - project: the project or client it belongs to, or "General".
    - para: one of \(FactRules.para.joined(separator: ", ")) (Projects have a goal and deadline; Areas are ongoing responsibilities; Resources are reference; Archives are inactive).
    - hierarchy: one of \(FactRules.hierarchy.joined(separator: ", ")). - date: YYYY-MM-DD, YYYY-MM or YYYY if the content shows one, else "".
    - stem: 2-6 plain words that say what the file is about (no dates, versions or extension). - reason: one concrete sentence (max 160 chars). - confidence: 0..1.
    Do not invent facts. Return only JSON: {"files":[{"id":"","stem":"","topic":"","project":"","para":"","hierarchy":"","date":"","reason":"","confidence":0.0}]}. Every input id must appear exactly once.
    """
    static let stems = """
    For each file, read its text and propose a short, meaningful name stem: 2-6 plain lowercase words saying what the document is, e.g. "harbor website kickoff notes".
    No dates, no version numbers, no extension, no punctuation. Keep a good existing name. Return only JSON: {"files":[{"id":"","stem":""}]}
    """
    static let folders = """
    Suggest a clear, meaningful folder name for each folder, based on the files inside. Use 1-4 lowercase kebab-case words. Keep a good existing name. Return only JSON: {"folders":[{"path":"","name":""}]}
    """
    private static func batches(_ files: [FileNode], _ size: Int, _ op: Operation?, _ what: String, _ f: (ArraySlice<FileNode>) throws -> Void) throws -> [String] {
        var errors: [String] = []
        for (n, i) in stride(from: 0, to: files.count, by: size).enumerated() {
            try op?.check()
            let b = files[i..<min(i + size, files.count)]
            do { try f(b) } catch let e as NestoraError where e.kind == .cancelled || e.kind == .swapStop { throw e } catch {
                errors.append("\(what) \(n + 1): \(describe(error))")
                if errors.count >= 2, n <= 1 { errors.append("Stopped asking the model; rules are used for the rest."); break }
            }
            op?.done = i + b.count; op?.item = b.last?.rel ?? ""
        }
        return errors
    }
    static func enrich(_ m: ModelServer, _ files: [FileNode], _ base: [String: Facts], batch: Int, op: Operation?) throws -> ([String: Facts], [String]) {
        var out = base
        let errs = try batches(files, max(1, batch), op, "batch") { b in
            let brief: [JSON] = b.map { f in ["id": .string(f.id), "name": .string(f.name), "path": .string(f.rel), "modified": .string(f.mtime), "text": .string(f.excerpt.cprefix(700)), "rule_guess": ["topic": .string(base[f.id]!.topic), "para": .string(base[f.id]!.para)]] }
            let rows = try JSON.extract(try m.chat(system: system, user: (["files": .array(brief)] as JSON).canonical, json: true))["files"].arr
            for f in b { if let r = rows.first(where: { $0["id"].text == f.id }) { out[f.id] = merge(base[f.id]!, r, m.name) } }
        }
        return (out, errs)
    }
    static func merge(_ b: Facts, _ r: JSON, _ engine: String) -> Facts {
        var o = b
        func v(_ k: String) -> String? { let t = r[k].text.trimmed; return t.isEmpty ? nil : t }
        func one(_ k: String, _ a: [String]) -> String? { let t = r[k].text.trimmed.lowercased(); return a.first { $0.lowercased() == t } }
        if let n = v("name") { o.newName = Names.standardize(n, b.ext, b.name) }
        o.para = one("para", FactRules.para) ?? b.para; o.hierarchy = one("hierarchy", FactRules.hierarchy) ?? b.hierarchy
        o.topic = v("topic")?.cprefix(40) ?? b.topic; o.project = (v("project") ?? b.project).cprefix(40)
        o.date = v("date").flatMap(Names.findDate) ?? b.date; o.reason = (v("reason") ?? b.reason).cprefix(200)
        o.confidence = max(0, min(1, r["confidence"].num ?? b.confidence)); o.stem = (v("stem") ?? b.stem).cprefix(80); o.engine = engine
        return o
    }
    static func nameStems(_ m: ModelServer, _ files: [FileNode], _ facts: inout [String: Facts], batch: Int, op: Operation?) throws -> (Int, [String]) {
        var n = 0, f = facts
        let errs = try batches(files, max(1, batch * 2), op, "names batch") { b in
            let brief: [JSON] = b.map { ["id": .string($0.id), "name": .string($0.name), "text": .string($0.excerpt.cprefix(500))] }
            for r in try JSON.extract(try m.chat(system: stems, user: (["files": .array(brief)] as JSON).canonical, json: true))["files"].arr {
                let s = r["stem"].text.trimmed
                if f[r["id"].text] != nil, !s.isEmpty { f[r["id"].text]!.stem = s.cprefix(80); n += 1 }
            }
        }
        facts = f
        return (n, errs)
    }
    static func folderNames(_ m: ModelServer, _ prop: Proposal) throws -> [String: String] {
        let dirs = prop.folders.filter { $0.contains("/") }
        if dirs.isEmpty { return [:] }
        let ask: [JSON] = dirs.map { d in ["path": .string(d), "contains": .strs(Array(pySorted(prop.targets.values.filter { $0.parentRel == d }.map(\.baseName)).prefix(20)))] }
        var out: [String: String] = [:]
        for r in try JSON.extract(try m.chat(system: folders, user: (["folders": .array(ask)] as JSON).canonical, json: true))["folders"].arr where dirs.contains(r["path"].text) && !r["name"].text.isEmpty {
            out[r["path"].text] = Names.standardizeFolder(r["name"].text)
        }
        return out
    }
    static func title(_ m: ModelServer, _ name: String, _ text: String) throws -> (String, Double) {
        let sys = "You name files. Reply with JSON only: {\"title\": \"...\", \"confidence\": 0.0-1.0}. The title is 2-8 words saying what the document is, in natural casing, no date, no file extension, no quotes. If unsure, give your best short guess with low confidence."
        let r = try JSON.extract(try m.chat(system: sys, user: "Current name: \(name)\nText:\n\(text.cprefix(1200))", json: true, maxTokens: 80, temperature: 0.1))
        return (r["title"].text.cprefix(120), max(0, min(1, r["confidence"].num ?? 0.6)))
    }
}
