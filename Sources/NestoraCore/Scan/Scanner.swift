// Reads a folder into a tree. Never follows symlinks, never opens bundles or cloud placeholders, never writes.
import Foundation

public struct FileNode: Identifiable {
    public var id: String, rel: String, name: String, ext: String, size: Int, mtime: String, mtimeNs: Int
    public var excerpt = "", meta: JSON = [:]
    public var parent: String { rel.parentRel }
    var json: JSON {
        ["id": .string(id), "rel": .string(rel), "name": .string(name), "ext": .string(ext), "size": .int(size), "mtime": .string(mtime),
         "mtime_ns": .int(mtimeNs), "excerpt": .string(excerpt), "meta": meta]
    }
    init(id: String, rel: String, name: String, ext: String, size: Int, mtime: String, mtimeNs: Int) {
        self.id = id; self.rel = rel; self.name = name; self.ext = ext; self.size = size; self.mtime = mtime; self.mtimeNs = mtimeNs
    }
    init(json j: JSON) {
        self.init(id: j["id"].text, rel: j["rel"].text, name: j["name"].text, ext: j["ext"].text, size: j["size"].int ?? 0, mtime: j["mtime"].text, mtimeNs: j["mtime_ns"].int ?? 0)
        excerpt = j["excerpt"].text; meta = j["meta"]
    }
}

public struct Tree {
    public var root: String, files: [FileNode] = [], dirs: [String] = [], note = "", skipped = 0
    public var stats: [String: Double] = [:], bundles: [String] = []
    public var byID: [String: FileNode] { Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) }) }
    public var totalSize: Int { files.reduce(0) { $0 + $1.size } }
    public var depth: Int { files.map { $0.rel.filter { $0 == "/" }.count }.max() ?? 0 }
}

public struct ScanConfig {
    public static let defaultSkipDirs = [".git", ".hg", ".svn", "node_modules", "__pycache__", ".venv", "venv", ".tox", ".mypy_cache", ".pytest_cache", ".next", "dist", "build", "target", ".idea", ".vscode", ".dirlume", ".Trash", ".cache", "_Sensitive_Data", "_Duplicates", ".obsidian"]
    static let ownDirs = [stateDir, "_Duplicates", "_Sensitive_Data"]
    public var skipDirs = defaultSkipDirs, skipFiles = [".DS_Store", "Thumbs.db", "desktop.ini", "*.dirlume.json"]
    public var includeHidden = false, maxFiles: Int?, extract = true, ocr = false, ignore: [String] = [], useCache = true, includeOwn = false, workers = 0
    public init() {}
    public init(settings s: Settings) {
        includeHidden = s["scan.include_hidden"].flag ?? false
        extract = s["scan.extract"].flag ?? true
        ocr = s["scan.ocr"].flag ?? false
        maxFiles = s["scan.max_files"].int
        useCache = s["scan.cache"].flag ?? true
        workers = s["scan.workers"].int ?? 0
        ignore = s["scan.ignore"].strings
    }
    func skipDir(_ n: String) -> Bool {
        if ScanConfig.ownDirs.contains(n), !includeOwn { return true }
        if n == ".obsidian" { return true }
        if !includeHidden, n.hasPrefix(".") { return true }
        return skipDirs.contains { globMatch(n, $0) }
    }
    func skipFile(_ n: String) -> Bool { (!includeHidden && n.hasPrefix(".")) || skipFiles.contains { globMatch(n, $0) } }
    static func ignored(_ patterns: [String], _ rel: String, isDir: Bool = false) -> Bool {
        for raw in patterns {
            var pat = raw.trimmed
            if pat.isEmpty || pat.hasPrefix("#") { continue }
            if pat.hasSuffix("/") { if !isDir { continue }; pat = String(pat.dropLast()) }
            let anchored = pat.hasPrefix("/")
            pat = pat.lstrip("/")
            if pat.contains("/") || anchored { if globMatch(rel, pat) || globMatch(rel, pat + "/*") { return true } } else if globMatch(rel.baseName, pat) { return true }
        }
        return false
    }
}

public enum Scanner {
    public static let ignoreFile = ".dirlumeignore"
    static func placeholder(_ name: String, _ st: FileStat) -> String {
        if name.hasPrefix("."), name.hasSuffix(".icloud") { return "icloud-stub" }
        if st.raw.flags & PathCheck.dataless != 0 { return "dataless" }
        // Zero blocks with a size means the bytes are not on this disk, except for tiny files stored inline.
        return st.size > 0 && st.raw.blocks == 0 && st.raw.flags & 0x20 == 0 ? "dataless" : ""
    }
    public static func readIgnore(_ root: String) -> [String] {
        (FS.text(root + "/" + ignoreFile) ?? "").split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
    }
    public static func scan(_ rootIn: String, _ cfg: ScanConfig = ScanConfig(), op: Operation = Operation("scan"), log: ActivityLog? = nil,
                            previous: Tree? = nil, cachePath: String? = nil) throws -> Tree {
        let root = FS.resolve(rootIn)
        guard FS.isDir(root) else { throw NestoraError(.missing, "\(root.baseName) is not a folder.") }
        let t0 = Date(), ignore = cfg.ignore + readIgnore(root)
        op.begin("Reading the folder")
        var tree = Tree(root: root)
        var blocked = 0, links = 0, ignored = 0, stubs = 0, placeholders = 0
        try FS.walk(root, onError: { blocked += 1; log?.add(.warn, "Cannot read the folder \($0)") }) { dir, dirs, files in
            try op.check()
            dirs = dirs.filter { n in
                let rel = joinPath(dir, n)
                if cfg.skipDir(n) || ScanConfig.ignored(ignore, rel, isDir: true) { ignored += 1; return false }
                if FS.isLink(root + "/" + rel) { links += 1; return false }
                if !Projects.bundleSuffix(n).isEmpty { tree.bundles.append(rel); return false }
                tree.dirs.append(rel)
                return true
            }
            for n in files {
                if n.hasPrefix("."), n.hasSuffix(".icloud") { stubs += 1; continue }
                if cfg.skipFile(n) || n == ignoreFile { continue }
                let rel = joinPath(dir, n)
                if ScanConfig.ignored(ignore, rel) { ignored += 1; continue }
                guard let st = FS.lstat(root + "/" + rel) else { blocked += 1; continue }
                if st.isLink { links += 1; continue }
                if !st.isFile { continue }
                if let m = cfg.maxFiles, tree.files.count >= m { tree.skipped += 1; continue }
                let ext = n.lstrip(".").contains(".") && !n.hasSuffix(".") ? n.rpart(".").tail.lowercased() : ""
                var f = FileNode(id: "", rel: rel, name: n, ext: ext, size: st.size, mtime: stamp("yyyy-MM-dd", st.mtime), mtimeNs: st.mtimeNs)
                let why = placeholder(n, st)
                if !why.isEmpty { f.meta = ["placeholder": .string(why)]; placeholders += 1 }
                tree.files.append(f)
                op.step(rel)
            }
        }
        let walkS = Date().timeIntervalSince(t0), t1 = Date()
        var reused = 0, cached = 0
        if cfg.extract {
            let cache = cfg.useCache ? try? ExtractCache(cachePath ?? AppPaths.cache + "/extract.sqlite") : nil
            let prev = previous?.root == root ? Dictionary(previous!.files.map { ($0.rel, $0) }, uniquingKeysWith: { a, _ in a }) : [:]
            var todo: [Int] = []
            for i in tree.files.indices where tree.files[i].meta["placeholder"].isNull {
                let f = tree.files[i]
                if let p = prev[f.rel], p.size == f.size, p.mtimeNs == f.mtimeNs {
                    tree.files[i].excerpt = p.excerpt; tree.files[i].meta = p.meta; reused += 1
                } else if let (ex, meta) = cache?.get(root, f, cfg.ocr) {
                    tree.files[i].excerpt = ex; tree.files[i].meta = meta; cached += 1
                } else { todo.append(i) }
            }
            op.begin("Reading text", tree.files.count)
            op.done = tree.files.count - todo.count
            let nodes = tree.files, results = Results(todo.count)
            let maxWorkers = cfg.workers > 0 ? cfg.workers : max(2, min(6, ProcessInfo.processInfo.activeProcessorCount))
            let workerCount = max(1, min(maxWorkers, todo.count))
            let nextIndex = AtomicCounter()
            let group = DispatchGroup()
            let workQueue = DispatchQueue(label: "nestora.scanner.extract", qos: .userInitiated, attributes: .concurrent)
            for _ in 0..<workerCount {
                group.enter()
                workQueue.async {
                    defer { group.leave() }
                    while !op.cancelled {
                        let k = nextIndex.next()
                        if k >= todo.count { break }
                        let f = nodes[todo[k]]
                        #if canImport(ObjectiveC)
                        let r = autoreleasepool { Extract.extract(root + "/" + f.rel, ext: f.ext, size: f.size, ocr: cfg.ocr) }
                        #else
                        let r = Extract.extract(root + "/" + f.rel, ext: f.ext, size: f.size, ocr: cfg.ocr)
                        #endif
                        results.set(k, r)
                        op.step(f.rel)
                    }
                }
            }
            group.wait()
            try op.check()
            for (k, i) in todo.enumerated() {
                guard let r = results.get(k) else { continue }
                tree.files[i].excerpt = r.0; tree.files[i].meta = r.1
                if let e = r.1["error"].str { log?.add(.warn, "\(tree.files[i].rel): \(e)") }
                if !r.1["encrypted"].isNull { log?.add(.warn, "\(tree.files[i].rel) is locked with a password, name rules only") }
            }
            cache?.put(root, todo.map { tree.files[$0] }, cfg.ocr)
        }
        tree.files.sort { cpLess($0.rel.lowercased(), $1.rel.lowercased()) }
        for i in tree.files.indices { tree.files[i].id = "f\(i + 1)" }
        tree.dirs = pySorted(tree.dirs)
        var note = "Scanned \(tree.files.count) files in \(tree.dirs.count) folders."
        if tree.skipped > 0 { note += " \(tree.skipped) left out after max_files=\(cfg.maxFiles ?? 0)." }
        if blocked > 0 { note += " \(blocked) could not be opened." }
        if links > 0 { note += " \(links) symlinks left alone." }
        if placeholders + stubs > 0 { note += " \(placeholders + stubs) cloud placeholders not downloaded: listed, never read." }
        tree.note = note
        let extracted = cfg.extract ? tree.files.count - reused - cached - placeholders : 0
        tree.stats = ["walk_s": walkS, "extract_s": Date().timeIntervalSince(t1), "files": Double(tree.files.count), "dirs": Double(tree.dirs.count),
                      "reused": Double(reused), "cached": Double(cached), "extracted": Double(extracted), "blocked": Double(blocked), "symlinks": Double(links),
                      "ignored": Double(ignored), "placeholders": Double(placeholders), "icloud_stubs": Double(stubs)]
        return tree
    }
    public static func defaultWorkerCap(_ requested: Int = 0) -> Int {
        requested > 0 ? requested : max(2, min(6, ProcessInfo.processInfo.activeProcessorCount))
    }
    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; let v = value; value += 1; return v }
    }
    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var v: [(String, JSON)?]
        init(_ n: Int) { v = Array(repeating: nil, count: n) }
        func set(_ i: Int, _ r: (String, JSON)) { lock.lock(); v[i] = r; lock.unlock() }
        func get(_ i: Int) -> (String, JSON)? { v[i] }
    }
}

/// Text already read, keyed by path, size and modification time. Kept outside the scanned folder.
final class ExtractCache {
    private let db: Database
    init(_ path: String) throws {
        db = try Database(path)
        FS.chmod(path, 0o600)
        try db.run("CREATE TABLE IF NOT EXISTS x (k TEXT PRIMARY KEY, excerpt TEXT, meta TEXT, used REAL)")
    }
    private func key(_ root: String, _ f: FileNode, _ ocr: Bool) -> String { Hash.sha256("1\0\(root)/\(f.rel)\0\(f.size)\0\(f.mtimeNs)\0\(ocr)") }
    func get(_ root: String, _ f: FileNode, _ ocr: Bool) -> (String, JSON)? {
        guard let r = try? db.run("SELECT excerpt, meta FROM x WHERE k = ?", [.text(key(root, f, ocr))]).first, let m = r[1].string, let meta = try? JSON.parse(m) else { return nil }
        return (r[0].string ?? "", meta)
    }
    func put(_ root: String, _ files: [FileNode], _ ocr: Bool) {
        try? db.transaction {
            for f in files { try db.run("INSERT OR REPLACE INTO x VALUES (?, ?, ?, ?)", [.text(key(root, f, ocr)), .text(f.excerpt), .text(f.meta.canonical), .real(Date().timeIntervalSince1970)]) }
        }
    }
}
