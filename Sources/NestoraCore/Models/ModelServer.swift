// Talks to a model server on this Mac or the local network. Cloud addresses are refused before any request, and so are
// redirects. Nestora never installs, starts or downloads a model: it uses what is already there, or works by rules.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum LocalOnly {
    static let cloud = ["x.ai", "openai.com", "anthropic.com", "googleapis.com", "groq.com", "mistral.ai", "together.ai", "together.xyz", "deepseek.com", "openrouter.ai", "perplexity.ai", "cohere.ai", "cohere.com", "fireworks.ai", "azure.com", "amazonaws.com"]
    public static func isLocal(host h: String) -> Bool {
        let h = h.lowercased().strip("[]").rstrip(".")
        if h.isEmpty || cloud.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return false }
        if h == "localhost" || h.hasSuffix(".localhost") { return true }
        if h.contains(":") {
            if h.hasPrefix("::ffff:") { return isLocal(host: String(h.dropFirst(7))) }
            return h == "::1" || h.hasPrefix("fc") || h.hasPrefix("fd") || ["fe8", "fe9", "fea", "feb"].contains(h.cprefix(3))
        }
        let q = h.split(separator: ".", omittingEmptySubsequences: false)
        if q.allSatisfy({ String($0).isDigits }) {
            let n = q.compactMap { Int($0) }
            guard n.count == 4, n.allSatisfy({ 0...255 ~= $0 }) else { return false }
            return n[0] == 127 || n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && 16...31 ~= n[1]) || (n[0] == 169 && n[1] == 254)
        }
        if [".local", ".lan", ".home.arpa", ".internal", ".localdomain"].contains(where: h.hasSuffix) { return true }
        return !h.contains(".") && h.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }
    @discardableResult
    public static func check(_ url: String) throws -> URL {
        guard let u = URL(string: url.trimmed), let s = u.scheme, ["http", "https"].contains(s.lowercased()), let h = u.host, !h.isEmpty else { throw NestoraError(.invalid, "The model address must start with http:// or https://, for example http://127.0.0.1:11434.") }
        guard isLocal(host: h) else { throw NestoraError(.refused, "Refused \(h): file contents never leave this Mac or the local network. Use a local address such as http://127.0.0.1:11434.") }
        return u
    }
}

public final class ModelServer {
    public enum API: String { case ollama, openai }
    public static let ollamaDefault = "http://127.0.0.1:11434", studioDefault = "http://127.0.0.1:1234"
    public static let fallbacks = ["qwen3.5:9b", "phi4-mini"]
    public let api: API, root: String, name: String
    public var model: String, timeout: Double, context: Int, note = "", guardSwap: SwapGuard?, op: Operation?, log: ActivityLog?, recycleEvery = 25
    public private(set) var requests = 0, recycles = 0
    private var last = "", sinceLoad = 0

    public init(api: API, root: String, name: String, model: String = "", timeout: Double = 120, context: Int = 8192) throws {
        self.api = api; self.root = ModelServer.base(root); self.name = name; self.model = model; self.timeout = timeout; self.context = context
        try LocalOnly.check(self.root)
    }
    static func base(_ e: String) -> String {
        var r = e.trimmed.rstrip("/")
        for s in ["/v1/chat/completions", "/chat/completions", "/v1/models", "/api/chat", "/api/generate", "/api/tags", "/v1", "/api"] where r.hasSuffix(s) { r = r.removingSuffix(s); break }
        return r
    }

    // MARK: finding a server
    public struct Found: Identifiable { public let name: String, url: String, reachable: Bool, models: [String]; public var id: String { name } }
    /// Looks for the optional servers. Used by Settings and Checks to say what is present and what to do if nothing is.
    public static func discover(_ s: Settings) -> [Found] {
        var list: [(String, API, String)] = [("Ollama", .ollama, ollamaURL(s)), ("LM Studio", .openai, s["llm.lmstudio_url"].text.isEmpty ? studioDefault : s["llm.lmstudio_url"].text)]
        if !s["llm.lan_url"].text.isEmpty { list.append(("Local network server", .openai, s["llm.lan_url"].text)) }
        return list.map { n, a, u in
            let m = (try? ModelServer(api: a, root: u, name: n)).flatMap { try? $0.installed() }
            return Found(name: n, url: base(u), reachable: m != nil, models: m ?? [])
        }
    }
    public static let guidance = "No local model server answered. Nestora works fully by rules without one. To add optional model ratings and titles, install and start Ollama (ollama.com) or LM Studio (lmstudio.ai), get a model there yourself, then press Check again. Nestora never downloads a model."
    static func ollamaURL(_ s: Settings) -> String {
        if !s["llm.ollama_url"].text.isEmpty { return s["llm.ollama_url"].text }
        let h = (ProcessInfo.processInfo.environment["OLLAMA_HOST"] ?? "").trimmed
        return h.isEmpty ? ollamaDefault : h.contains("://") ? h : "http://" + h
    }
    /// Ollama first, LM Studio when Ollama does not answer, or a named server on the local network.
    public static func connect(_ s: Settings, model wanted: String = "", op: Operation? = nil, log: ActivityLog? = nil) throws -> ModelServer {
        if s["llm.rules_only"].flag ?? true, wanted.isEmpty { throw NestoraError(.model, "Rules only is on, so no model is used.") }
        let prov = s["llm.provider"].text, timeout = s["llm.timeout"].num ?? 120, ctx = s["llm.context"].int ?? 8192
        var tries: [(String, API, String)] = []
        if prov == "lan" || prov == "openai" { tries = [("Local network server", .openai, s["llm.lan_url"].text.isEmpty ? s["llm.endpoint"].text : s["llm.lan_url"].text)] }
        else {
            if prov != "lmstudio" { tries.append(("Ollama", .ollama, ollamaURL(s))) }
            tries.append(("LM Studio", .openai, s["llm.lmstudio_url"].text.isEmpty ? studioDefault : s["llm.lmstudio_url"].text))
        }
        for (n, a, u) in tries {
            let m = try ModelServer(api: a, root: u, name: n, timeout: timeout, context: ctx)
            guard let have = try? m.installed() else { continue }
            m.op = op; m.log = log; m.guardSwap = SwapGuard(settings: s); m.recycleEvery = s["deep.recycle_every"].int ?? 25
            try m.pick(wanted.isEmpty ? s["llm.model"].text : wanted, have)
            return m
        }
        throw NestoraError(.model, "No local model server answered (\(tries.map { "\($0.0) \($0.2)" }.joined(separator: ", "))). Rules are used instead.")
    }
    static func has(_ n: String, _ have: [String]) -> Bool { let b = n.removingSuffix(":latest"); return !n.isEmpty && (have.contains(n) || have.contains(b) || have.contains(b + ":latest")) }
    func pick(_ wanted: String, _ have: [String]) throws {
        let order = ([wanted.trimmed] + ModelServer.fallbacks).filter { !$0.isEmpty }
        guard let m = order.first(where: { ModelServer.has($0, have) }) else { throw NestoraError(.model, "None of \(order.joined(separator: ", ")) is installed on \(name). Rules are used instead; models are never downloaded.") }
        model = m
        note = m == wanted.trimmed || wanted.trimmed.isEmpty ? "model \(m)" : "model \(m) (\(wanted) is not installed)"
    }
    public func installed() throws -> [String] {
        let j = try send(api == .ollama ? "/api/tags" : "/v1/models", nil, timeout: 2)
        let a = api == .ollama ? j["models"] : j["data"]
        guard case .array(let rows) = a else { throw NestoraError(.model, "\(name) did not list its models.") }
        return rows.compactMap { $0["name"].str ?? $0["model"].str ?? $0["id"].str }.filter { !$0.isEmpty }
    }

    // MARK: requests
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]; c.httpCookieStorage = nil; c.urlCache = nil
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private final class Box: @unchecked Sendable { var data: Data?, resp: URLResponse?, err: Error? }
    private func send(_ path: String, _ body: JSON?, timeout t: Double) throws -> JSON {
        var r = URLRequest(url: try LocalOnly.check(root + path), timeoutInterval: t)
        if let b = body { r.httpMethod = "POST"; r.httpBody = Data(b.canonical.utf8); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let sem = DispatchSemaphore(value: 0), box = Box()
        let task = ModelServer.session.dataTask(with: r) { d, resp, e in box.data = d; box.resp = resp; box.err = e; sem.signal() }
        task.resume()
        let end = Date().addingTimeInterval(t + 5)
        while sem.wait(timeout: .now() + 0.2) == .timedOut {
            if op?.cancelled == true { task.cancel(); throw NestoraError(.cancelled, "Cancelled.") }
            if Date() > end { task.cancel(); throw NestoraError(.model, "The model did not answer within \(general(t)) s.") }
        }
        if let e = box.err { throw NestoraError(.model, (e as NSError).code == NSURLErrorTimedOut ? "The model did not answer within \(general(t)) s." : "\(name) is not reachable at \(root).") }
        let code = (box.resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let d = box.data else { throw NestoraError(.model, "\(name) returned an error (\(code)).") }
        guard let j = try? JSON.parse(d) else { throw NestoraError(.model, "\(name) did not reply with JSON.") }
        return j
    }
    /// Before each request: swap is checked, and the runner is unloaded now and then so it cannot grow for ever.
    private func before(_ m: String) throws {
        try op?.check()
        last = m
        switch guardSwap?.check() ?? .off {
        case .stop:
            unload()
            throw NestoraError(.swapStop, "Swap protection stopped the model: used swap grew by \(Int(guardSwap!.growth)) MB (limit \(general(guardSwap!.stopMB)) MB). Nothing partial was written. Answers so far are kept, so running it again continues from there.")
        case .warn:
            log?.add(.warn, "Used swap grew by \(Int(guardSwap!.growth)) MB; the model was unloaded once to free memory.")
            unload()
        default: break
        }
        if recycleEvery > 0, sinceLoad >= recycleEvery { unload() }
        requests += 1; sinceLoad += 1
    }
    public func unload() {
        guard api == .ollama, !last.isEmpty else { return }
        if (try? send("/api/generate", ["model": .string(last), "keep_alive": 0], timeout: 30)) != nil { recycles += 1 }
        sinceLoad = 0
    }
    public func finish() { if requests > 0 { unload() } }
    public func chat(model m: String? = nil, system: String, user: String, json: Bool = false, maxTokens: Int = 4096, temperature: Double = 0.2) throws -> String {
        let m = m.flatMap { $0.isEmpty ? nil : $0 } ?? model, msgs: JSON = [["role": "system", "content": .string(system)], ["role": "user", "content": .string(user)]]
        try before(m)
        var text = ""
        if api == .ollama {
            var b: JSON = ["model": .string(m), "messages": msgs, "stream": false, "think": false, "keep_alive": "10m", "options": ["temperature": .double(temperature), "num_ctx": .int(context), "num_predict": .int(maxTokens)]]
            if json { b["format"] = "json" }
            text = try send("/api/chat", b, timeout: timeout)["message"]["content"].text
        } else {
            text = try send("/v1/chat/completions", ["model": .string(m), "messages": msgs, "temperature": .double(temperature), "max_tokens": .int(maxTokens)], timeout: timeout)["choices"].arr.first?["message"]["content"].text ?? ""
        }
        if text.trimmed.isEmpty { throw NestoraError(.model, "The model gave an empty reply.") }
        return text
    }
    public func embed(_ texts: [String], model m: String, op: Operation? = nil) throws -> [[Double]] {
        var out: [[Double]] = []
        for i in stride(from: 0, to: texts.count, by: 64) {
            try before(m)
            let part = Array(texts[i..<min(i + 64, texts.count)]).map { $0.isEmpty ? " " : $0.cprefix(2000) }, b: JSON = ["model": .string(m), "input": .strs(part)]
            let rows = api == .ollama ? try send("/api/embed", b, timeout: timeout)["embeddings"].arr : try send("/v1/embeddings", b, timeout: timeout)["data"].arr.sorted { ($0["index"].int ?? 0) < ($1["index"].int ?? 0) }.map { $0["embedding"] }
            if rows.count != part.count { throw NestoraError(.model, "The embedding server returned the wrong number of vectors.") }
            out += rows.map { $0.arr.map { $0.num ?? 0 } }
            op?.done += part.count
        }
        return out
    }
    func caption(_ path: String, model m: String) throws -> String {
        guard api == .ollama, let d = FileManager.default.contents(atPath: path) else { throw NestoraError(.model, "Captions need Ollama.") }
        try before(m)
        return try send("/api/generate", ["model": .string(m), "stream": false, "images": [.string(d.base64EncodedString())],
            "prompt": "Describe this image in one short factual sentence (max 20 words) for filing it: what kind of picture or document it is and its subject. No names of people."], timeout: timeout)["response"].text.compacted.cprefix(300)
    }
}
