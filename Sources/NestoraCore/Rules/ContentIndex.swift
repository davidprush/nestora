// A content index of one folder: every file with its SHA-256, kept in this Mac's cache and never inside the folder.
// A second run reads only files whose size, time or identity changed.
import Foundation

public struct IndexRow { public var rel: String, name: String, ext: String, kind: String, isDir: Bool, size: Int, mtimeNs: Int, dev: Int, ino: Int, sha: String, skip: String, hint: String }

public struct IndexSummary {
    public var path = "", files = 0, dirs = 0, hashed = 0, reused = 0, skipped = 0, bytes = 0, errors = 0, resumed = false, seconds = 0.0
    public var lines: [String] {
        ["index: \(files) files · \(dirs) folders · hashed \(hashed) (\(formatBytes(bytes))) · unchanged \(reused) · skipped \(skipped) · errors \(errors)\(resumed ? " · continued an unfinished scan" : "")", "index file: \(path)"]
    }
}

public enum ContentIndex {
    static let kinds: [String: String] = {
        var m: [String: String] = [:]
        for (k, e) in ["document": "pdf doc docx odt rtf txt md markdown rst tex pages epub mobi org log nfo", "spreadsheet": "xls xlsx xlsm ods csv tsv numbers", "presentation": "ppt pptx pps ppsx odp key",
                       "image": "jpg jpeg png gif bmp tif tiff webp heic heif svg ico raw cr2 cr3 nef arw dng psd ai eps", "audio": "mp3 m4a aac wav flac ogg oga opus aif aiff wma mid midi caf",
                       "video": "mp4 m4v mov avi mkv webm wmv flv mpg mpeg 3gp mts", "archive": "zip tar gz tgz bz2 tbz xz txz 7z rar dmg iso pkg zst lz lzma cab jar",
                       "code": "py pyi ipynb js mjs cjs ts tsx jsx java kt swift c h cc cpp hpp cs go rs rb php sh bash zsh fish ps1 sql r pl lua dart html htm css scss sass less json yaml yml toml ini cfg xml plist vue svelte"] { for x in e.split(separator: " ") { m[String(x)] = k } }
        return m
    }()
    public static func path(for root: String) -> String { ProcessInfo.processInfo.environment["NESTORA_INDEX"] ?? "\(AppPaths.cache)/indexes/\(Hash.sha256(FS.resolve(root))).sqlite" }
    private static func open(_ p: String) throws -> Database {
        try FS.mkdirs(p.parentRel, mode: 0o700)
        let db = try Database(p)
        FS.chmod(p, 0o600)
        try db.run("CREATE TABLE IF NOT EXISTS files (rel TEXT PRIMARY KEY, name TEXT, ext TEXT, kind TEXT, is_dir INT, size INT, mtime_ns INT, dev INT, ino INT, sha256 TEXT, skip_reason TEXT, hint TEXT, seen INT)")
        try db.run("CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)")
        return db
    }
    @discardableResult
    public static func build(_ rootIn: String, config: ScanConfig = ScanConfig(), path p: String? = nil, op: Operation = Operation("index")) throws -> IndexSummary {
        let root = try PathCheck.check(rootIn, .root, mustExist: true), path = p ?? self.path(for: root), t0 = Date()
        if path.isUnder(root) { throw NestoraError(.refused, "The index file must be outside the folder it describes.") }
        let db = try open(path)
        var meta = [String: String](), prev: [String: [Database.Value]] = [:], s = IndexSummary()
        for r in try db.run("SELECT k, v FROM meta") { meta[r[0].string ?? ""] = r[1].string }
        if let old = meta["root"], old != root { throw NestoraError(.invalid, "This index file belongs to another folder.") }
        for r in try db.run("SELECT rel, size, mtime_ns, dev, ino, sha256 FROM files WHERE is_dir = 0") { prev[r[0].string ?? ""] = r }
        s.path = path; s.resumed = meta["completed_at"] == "" && !prev.isEmpty
        let run = (Int(meta["run"] ?? "") ?? 0) + 1
        for (k, v) in ["root": root, "completed_at": "", "run": String(run), "hash_algo": "sha256"] { try db.run("INSERT OR REPLACE INTO meta VALUES (?, ?)", [.text(k), .text(v)]) }
        let ignore = config.ignore + Scanner.readIgnore(root)
        op.begin("Indexing contents")
        var batch: [[Database.Value]] = []
        func flush() throws { try db.transaction { for b in batch { try db.run("INSERT OR REPLACE INTO files VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)", b) } }; batch = [] }
        func put(_ rel: String, _ st: FileStat, dir: Bool, sha: String = "", skip: String = "") throws {
            let n = rel.baseName, ext = !dir && n.lstrip(".").contains(".") && !n.hasSuffix(".") ? n.rpart(".").tail.lowercased() : ""
            let hint = dir || !skip.isEmpty ? "" : Sensitive.best(Sensitive.nameHits(n))?.category ?? ""
            batch.append([.text(rel), .text(n), .text(ext), .text(dir ? "dir" : kinds[ext] ?? "other"), .int(dir ? 1 : 0), .int(st.size), .int(st.mtimeNs), .int(Int(st.raw.dev)), .int(Int(st.raw.ino)), .text(sha), .text(skip), .text(hint), .int(run)])
            if batch.count >= 500 { try flush() }
        }
        try FS.walk(root) { dir, dn, fn in
            try op.check()
            dn = try dn.filter { n in
                let rel = joinPath(dir, n)
                guard let st = FS.lstat(root + "/" + rel), !config.skipDir(n), !ScanConfig.ignored(ignore, rel, isDir: true), !st.isLink else { return false }
                let bundle = !Projects.bundleSuffix(n).isEmpty
                try put(rel, st, dir: true, skip: bundle ? "bundle" : "")
                if !bundle { s.dirs += 1 }
                return !bundle
            }
            for n in fn {
                let rel = joinPath(dir, n)
                if config.skipFile(n) || n == Scanner.ignoreFile || ScanConfig.ignored(ignore, rel) { continue }
                guard let st = FS.lstat(root + "/" + rel) else { s.errors += 1; continue }
                if let m = config.maxFiles, s.files >= m { s.skipped += 1; continue }
                try op.check()
                if st.isLink { try put(rel, st, dir: false, skip: "symlink"); s.skipped += 1; continue }
                if !st.isFile { continue }
                s.files += 1
                let why = Scanner.placeholder(n, st)
                if !why.isEmpty { try put(rel, st, dir: false, skip: why); s.skipped += 1; continue }
                if let p = prev[rel], p[1].int == st.size, p[2].int == st.mtimeNs, p[3].int == Int(st.raw.dev), p[4].int == Int(st.raw.ino), let h = p[5].string, h.count == 64 {
                    try put(rel, st, dir: false, sha: h); s.reused += 1
                } else if let h = try? Hash.file(root + "/" + rel) { try put(rel, st, dir: false, sha: h); s.hashed += 1; s.bytes += st.size } else { try put(rel, st, dir: false, skip: "unreadable"); s.errors += 1 }
                op.step(rel)
            }
        }
        try flush()
        try db.run("DELETE FROM files WHERE seen <> ?", [.int(run)])
        try db.run("INSERT OR REPLACE INTO meta VALUES ('completed_at', ?)", [.text(stamp())])
        s.seconds = Date().timeIntervalSince(t0)
        return s
    }
    public static func rows(_ root: String, path p: String? = nil, fresh: Bool = false) throws -> [IndexRow] {
        let r = FS.resolve(root), path = p ?? self.path(for: r)
        guard FS.isFile(path) else { throw NestoraError(.missing, "There is no index for this folder yet. Build it first.") }
        let db = try open(path)
        if (try db.run("SELECT v FROM meta WHERE k = 'completed_at'").first?[0].string ?? "").isEmpty { throw NestoraError(.missing, "The index of this folder is unfinished. Build it again.") }
        let out = try db.run("SELECT rel, name, ext, kind, is_dir, size, mtime_ns, dev, ino, sha256, skip_reason, hint FROM files ORDER BY rel").map { v in
            IndexRow(rel: v[0].string ?? "", name: v[1].string ?? "", ext: v[2].string ?? "", kind: v[3].string ?? "", isDir: v[4].int == 1, size: v[5].int, mtimeNs: v[6].int, dev: v[7].int, ino: v[8].int, sha: v[9].string ?? "", skip: v[10].string ?? "", hint: v[11].string ?? "")
        }
        if fresh { for x in out where !x.isDir && x.skip.isEmpty { guard let s = FS.lstat(r + "/" + x.rel), s.size == x.size, s.mtimeNs == x.mtimeNs else { throw NestoraError(.changed, "The index is out of date (a file changed since it was built). Build it again.") } } }
        return out
    }
}
