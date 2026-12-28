// Optional help from a local model: better facts per file, plain-word names, folder names and tidy titles.
// Enforces per-run/daily token & call budgets and SQLite content-hash caching, falling back cleanly to deterministic rules.
import Foundation

public enum Assistant {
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
    private static let systemPromptHash = Hash.sha256(system)
    private static let stemsPromptHash = Hash.sha256(stems)

    private static func contentHash(_ f: FileNode) -> String {
        Hash.sha256("\(f.name)\0\(f.size)\0\(f.mtimeNs)\0\(f.excerpt.cprefix(700))")
    }

    private static func batches(_ files: [FileNode], _ size: Int, _ op: Operation?, _ what: String, _ f: (ArraySlice<FileNode>) throws -> Bool) throws -> [String] {
        var errors: [String] = []
        for (n, i) in stride(from: 0, to: files.count, by: size).enumerated() {
            try op?.check()
            let b = files[i..<min(i + size, files.count)]
            do {
                let keepGoing = try f(b)
                if !keepGoing { break }
            } catch let e as NestoraError where e.kind == .cancelled || e.kind == .swapStop { throw e } catch {
                errors.append("\(what) \(n + 1): \(describe(error))")
                if errors.count >= 2, n <= 1 { errors.append("Stopped asking the model; rules are used for the rest."); break }
            }
            op?.done = i + b.count; op?.item = b.last?.rel ?? ""
        }
        return errors
    }

    public static func enrich(
        _ m: ModelServer,
        _ files: [FileNode],
        _ base: [String: Facts],
        batch: Int,
        budget: AIBudgetManager? = nil,
        cache: AIResultCache? = nil,
        strategy: String = "",
        op: Operation? = nil
    ) throws -> ([String: Facts], [String]) {
        var out = base
        var budgetNotes: [String] = []
        let useCache = (budget?.config.cacheEnabled ?? true) && cache != nil
        var uncached: [FileNode] = []

        for f in files {
            guard let b = base[f.id] else { continue }
            if useCache, let cache {
                let ck = AIResultCache.key(contentHash: contentHash(f), promptHash: systemPromptHash, model: m.model, strategy: strategy)
                if let hit = cache.get(key: ck) {
                    out[f.id] = merge(b, hit.value, m.name + " (cache)")
                    budget?.recordCacheHit(savedTokens: max(1, hit.tokens))
                    continue
                }
                budget?.recordCacheMiss()
            }
            uncached.append(f)
        }

        let errs = try batches(uncached, max(1, batch), op, "batch") { b in
            let brief: [JSON] = b.map { f in ["id": .string(f.id), "name": .string(f.name), "path": .string(f.rel), "modified": .string(f.mtime), "text": .string(f.excerpt.cprefix(700)), "rule_guess": ["topic": .string(base[f.id]!.topic), "para": .string(base[f.id]!.para)]] }
            let payload = (["files": .array(brief)] as JSON).canonical
            let est = AIBudgetManager.estimateTokens(system) + AIBudgetManager.estimateTokens(payload) + b.count * 64
            if let budget {
                let gate = budget.canSpend(estimatedTokens: est)
                if !gate.allowed {
                    budgetNotes.append(gate.reason)
                    return false
                }
            }
            let reply = try m.chat(system: system, user: payload, json: true)
            let actualTokens = AIBudgetManager.estimateTokens(system) + AIBudgetManager.estimateTokens(payload) + AIBudgetManager.estimateTokens(reply)
            budget?.recordCall(tokens: actualTokens)
            let rows = try JSON.extract(reply)["files"].arr
            let perItemTokens = max(1, actualTokens / max(1, b.count))
            for f in b {
                if let r = rows.first(where: { $0["id"].text == f.id }) {
                    out[f.id] = merge(base[f.id]!, r, m.name)
                    if useCache, let cache {
                        let ck = AIResultCache.key(contentHash: contentHash(f), promptHash: systemPromptHash, model: m.model, strategy: strategy)
                        cache.put(key: ck, value: r, tokens: perItemTokens)
                    }
                }
            }
            return true
        }
        return (out, budgetNotes + errs)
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

    public static func nameStems(
        _ m: ModelServer,
        _ files: [FileNode],
        _ facts: inout [String: Facts],
        batch: Int,
        budget: AIBudgetManager? = nil,
        cache: AIResultCache? = nil,
        op: Operation? = nil
    ) throws -> (Int, [String]) {
        var n = 0, f = facts
        var budgetNotes: [String] = []
        let useCache = (budget?.config.cacheEnabled ?? true) && cache != nil
        var uncached: [FileNode] = []

        for file in files {
            if useCache, let cache {
                let ck = AIResultCache.key(contentHash: contentHash(file), promptHash: stemsPromptHash, model: m.model, strategy: "stems")
                if let hit = cache.get(key: ck), let s = hit.value["stem"].str, !s.isEmpty, f[file.id] != nil {
                    f[file.id]!.stem = s.cprefix(80)
                    n += 1
                    budget?.recordCacheHit(savedTokens: max(1, hit.tokens))
                    continue
                }
                budget?.recordCacheMiss()
            }
            uncached.append(file)
        }

        let errs = try batches(uncached, max(1, batch * 2), op, "names batch") { b in
            let brief: [JSON] = b.map { ["id": .string($0.id), "name": .string($0.name), "text": .string($0.excerpt.cprefix(500))] }
            let payload = (["files": .array(brief)] as JSON).canonical
            let est = AIBudgetManager.estimateTokens(stems) + AIBudgetManager.estimateTokens(payload) + b.count * 24
            if let budget {
                let gate = budget.canSpend(estimatedTokens: est)
                if !gate.allowed {
                    budgetNotes.append(gate.reason)
                    return false
                }
            }
            let reply = try m.chat(system: stems, user: payload, json: true)
            let actualTokens = AIBudgetManager.estimateTokens(stems) + AIBudgetManager.estimateTokens(payload) + AIBudgetManager.estimateTokens(reply)
            budget?.recordCall(tokens: actualTokens)
            let perItemTokens = max(1, actualTokens / max(1, b.count))
            let rows = try JSON.extract(reply)["files"].arr
            for r in rows {
                let s = r["stem"].text.trimmed
                if f[r["id"].text] != nil, !s.isEmpty {
                    f[r["id"].text]!.stem = s.cprefix(80)
                    n += 1
                    if useCache, let cache, let file = b.first(where: { $0.id == r["id"].text }) {
                        let ck = AIResultCache.key(contentHash: contentHash(file), promptHash: stemsPromptHash, model: m.model, strategy: "stems")
                        cache.put(key: ck, value: ["stem": .string(s)], tokens: perItemTokens)
                    }
                }
            }
            return true
        }
        facts = f
        return (n, budgetNotes + errs)
    }

    static func folderNames(_ m: ModelServer, _ prop: Proposal, budget: AIBudgetManager? = nil) throws -> [String: String] {
        let dirs = prop.folders.filter { $0.contains("/") }
        if dirs.isEmpty { return [:] }
        let ask: [JSON] = dirs.map { d in ["path": .string(d), "contains": .strs(Array(pySorted(prop.targets.values.filter { $0.parentRel == d }.map(\.baseName)).prefix(20)))] }
        let payload = (["folders": .array(ask)] as JSON).canonical
        let est = AIBudgetManager.estimateTokens(folders) + AIBudgetManager.estimateTokens(payload) + dirs.count * 24
        if let budget, !budget.canSpend(estimatedTokens: est).allowed { return [:] }
        let reply = try m.chat(system: folders, user: payload, json: true)
        budget?.recordCall(tokens: AIBudgetManager.estimateTokens(folders) + AIBudgetManager.estimateTokens(payload) + AIBudgetManager.estimateTokens(reply))
        var out: [String: String] = [:]
        for r in try JSON.extract(reply)["folders"].arr where dirs.contains(r["path"].text) && !r["name"].text.isEmpty {
            out[r["path"].text] = Names.standardizeFolder(r["name"].text)
        }
        return out
    }

    static func title(_ m: ModelServer, _ name: String, _ text: String, budget: AIBudgetManager? = nil, cache: AIResultCache? = nil) throws -> (String, Double) {
        let sys = "You name files. Reply with JSON only: {\"title\": \"...\", \"confidence\": 0.0-1.0}. The title is 2-8 words saying what the document is, in natural casing, no date, no file extension, no quotes. If unsure, give your best short guess with low confidence."
        let user = "Current name: \(name)\nText:\n\(text.cprefix(1200))"
        let useCache = (budget?.config.cacheEnabled ?? true) && cache != nil
        let ck = AIResultCache.key(contentHash: Hash.sha256(user), promptHash: Hash.sha256(sys), model: m.model, strategy: "title")
        if useCache, let cache, let hit = cache.get(key: ck) {
            budget?.recordCacheHit(savedTokens: max(1, hit.tokens))
            return (hit.value["title"].text.cprefix(120), max(0, min(1, hit.value["confidence"].num ?? 0.6)))
        }
        if useCache { budget?.recordCacheMiss() }
        let est = AIBudgetManager.estimateTokens(sys) + AIBudgetManager.estimateTokens(user) + 80
        if let budget, !budget.canSpend(estimatedTokens: est).allowed { return ("", 0.0) }
        let reply = try m.chat(system: sys, user: user, json: true, maxTokens: 80, temperature: 0.1)
        let toks = AIBudgetManager.estimateTokens(sys) + AIBudgetManager.estimateTokens(user) + AIBudgetManager.estimateTokens(reply)
        budget?.recordCall(tokens: toks)
        let r = try JSON.extract(reply)
        if useCache, let cache { cache.put(key: ck, value: r, tokens: toks) }
        return (r["title"].text.cprefix(120), max(0, min(1, r["confidence"].num ?? 0.6)))
    }
}
