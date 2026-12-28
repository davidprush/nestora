// Search, folder figures and reports. All read-only.
import Foundation
#if canImport(CoreServices)
import CoreServices
#endif

public enum Search {
    public static let help = "words match name, path and content · \"exact phrase\" · -exclude · ext:pdf,docx · kind:Images · tag:x · size>2MB · after:2024-01 before:2025 · path:Projects · name:report · topic:Taxes · dup:yes"
    struct Query { var words: [String] = [], exclude: [String] = [], filters: [(not: Bool, key: String, op: String, val: String)] = [] }
    private static let filter = Rx(#"^(-?)(ext|kind|tag|size|after|before|path|name|topic|project|dup|engine)(:|>=|<=|>|<|=)(.+)$"#, Rx.i)
    static func split(_ s: String) -> [String] {
        var out: [String] = [], cur = "", q: Character?, any = false
        for c in s {
            if let k = q { if c == k { q = nil } else { cur.append(c) } } else if c == "\"" || c == "'" { q = c; any = true }
            else if c.isWhitespace { if any || !cur.isEmpty { out.append(cur) }; cur = ""; any = false } else { cur.append(c) }
        }
        if q != nil { return s.split(whereSeparator: \.isWhitespace).map(String.init) }
        return any || !cur.isEmpty ? out + [cur] : out
    }
    static func parse(_ t: String) -> Query {
        var q = Query()
        for p in split(t) {
            if let m = filter.match(p) { q.filters.append((!m[1]!.isEmpty, m[2]!.lowercased(), m[3]!, m[4]!)) }
            else if p.hasPrefix("-"), p.count > 1 { q.exclude.append(String(p.dropFirst()).lowercased()) } else if !p.isEmpty { q.words.append(p.lowercased()) }
        }
        return q
    }
    public static func run(_ tree: Tree, _ facts: [String: Facts], _ text: String, dupes: Set<String> = []) throws -> [FileNode] {
        let q = parse(text), sizes = try q.filters.map { $0.key == "size" ? try UserRule.size(.string($0.val)) : 0 }
        return tree.files.filter { f in
            let fa = facts[f.id], hay = "\(f.rel) \(f.excerpt.cprefix(3000)) \(fa?.tags.joined(separator: " ") ?? "")".lowercased()
            if q.words.contains(where: { !hay.contains($0) }) || q.exclude.contains(where: { hay.contains($0) }) { return false }
            for (n, x) in q.filters.enumerated() {
                let v = x.val.lowercased(), list = v.split(separator: ",").map { String($0).trimmed }, ok: Bool
                switch x.key {
                case "ext": ok = list.contains { $0.lstrip(".") == f.ext.lowercased() }
                case "kind": ok = list.contains(fa?.kind.lowercased() ?? "")
                case "tag": ok = fa?.tags.contains { list.contains($0.lowercased()) } ?? false
                case "size": let s = Double(f.size), z = sizes[n]; ok = x.op == ">" ? s > z : x.op == "<" ? s < z : x.op == ">=" ? s >= z : x.op == "<=" ? s <= z : s == z
                case "after", "before": let d = (fa.map { $0.date.isEmpty ? f.mtime : $0.date } ?? f.mtime).cprefix(x.val.clen); ok = x.key == "after" ? !cpLess(d, x.val) : cpLess(d, x.val)
                case "path": ok = f.rel.lowercased().contains(v)
                case "name": ok = f.name.lowercased().contains(v)
                case "topic": ok = fa?.topic.lowercased().contains(v) ?? false
                case "project": ok = fa?.project.lowercased().contains(v) ?? false
                case "engine": ok = fa?.engine.lowercased().contains(v) ?? false
                default: ok = dupes.contains(f.rel) == ["yes", "true", "1"].contains(v)
                }
                if ok == x.not { return false }
            }
            return true
        }
    }
}

public struct FolderStats {
    public var files = 0, folders = 0, bytes = 0, zeroByte = 0, depth = 0, empty: [String] = [], badNames: [String] = [], longNames = 0
    public var kinds: [(name: String, files: Int, bytes: Int)] = [], extensions: [(String, Int)] = [], years: [(String, Int)] = [], largest: [(String, Int)] = [], perFolder: [(String, Int)] = []
    public init(_ tree: Tree, _ facts: [String: Facts]) {
        var k = Counter(), kb: [String: Int] = [:], ex = Counter(), y = Counter(), used = Set<String>(), top = Counter()
        for f in tree.files {
            let fa = facts[f.id], kind = fa?.kind ?? "Other", d = fa.map { $0.date.isEmpty ? f.mtime : $0.date } ?? f.mtime
            k.add(kind); kb[kind, default: 0] += f.size; ex.add(f.ext.isEmpty ? "(none)" : f.ext); y.add(d.cprefix(4).isDigits ? d.cprefix(4) : "undated"); used.formUnion(f.parent.pathPrefixes)
            top.add(f.rel.contains("/") ? String(f.rel.prefix { $0 != "/" }) : "(top level)")
            if f.size == 0 { zeroByte += 1 }
            if !Naming.issues(f.name).isEmpty { badNames.append(f.rel) }
            if f.name.clen > 80 { longNames += 1 }
        }
        files = tree.files.count; folders = tree.dirs.count; bytes = tree.totalSize; depth = tree.depth; empty = tree.dirs.filter { !used.contains($0) }
        kinds = k.mostCommon.map { ($0.0, $0.1, kb[$0.0] ?? 0) }; extensions = Array(ex.mostCommon.prefix(12)); years = y.mostCommon.sorted { cpLess($0.0, $1.0) }; perFolder = top.mostCommon
        largest = tree.files.enumerated().sorted { $0.element.size == $1.element.size ? $0.offset < $1.offset : $0.element.size > $1.element.size }.prefix(10).map { ($0.element.rel, $0.element.size) }
    }
    public var json: JSON {
        ["files": .int(files), "folders": .int(folders), "bytes": .int(bytes), "zero_byte": .int(zeroByte), "empty_folders": .int(empty.count), "max_depth": .int(depth), "long_names": .int(longNames), "non_portable_count": .int(badNames.count), "non_portable_names": .strs(Array(badNames.prefix(50))),
         "kinds": .object(Dictionary(uniqueKeysWithValues: kinds.map { ($0.name, ["files": .int($0.files), "bytes": .int($0.bytes)]) })), "top_extensions": .counts(Dictionary(uniqueKeysWithValues: extensions)), "years": .counts(Dictionary(uniqueKeysWithValues: years)),
         "largest": .array(largest.map { [.string($0.0), .int($0.1)] })]
    }
    public var text: String {
        ["\(files) files · \(folders) folders · \(formatBytes(bytes)) · depth \(depth)", "zero-byte files \(zeroByte) · empty folders \(empty.count) · names other systems refuse \(badNames.count) · names over 80 characters \(longNames)",
         "by kind:  " + kinds.map { "\($0.name) \($0.files) (\(formatBytes($0.bytes)))" }.joined(separator: " · "), "by year:  " + years.map { "\($0.0) \($0.1)" }.joined(separator: " · "),
         "top ext:  " + extensions.map { ".\($0.0) \($0.1)" }.joined(separator: " · "), "largest:  " + largest.prefix(5).map { "\($0.0) (\(formatBytes($0.1)))" }.joined(separator: " · ")].joined(separator: "\n")
    }
}

public enum Report {
    public static let formats = ["md", "csv", "json"]
    public static func write(_ tree: Tree, _ prop: Proposal, _ facts: [String: Facts], _ fmt: String) throws -> String {
        let by = tree.byID, rows: [JSON] = prop.targets.sorted { cpLess($0.value.lowercased(), $1.value.lowercased()) }.compactMap { id, dst in
            guard let f = by[id] else { return nil }
            let fa = facts[id]
            return ["id": .string(id), "from": .string(f.rel), "to": .string(dst), "changed": .bool(!f.rel.same(dst)), "size": .int(f.size), "kind": .string(fa?.kind ?? ""), "engine": .string(fa?.engine ?? ""), "reason": .string(fa?.reason ?? ""), "tags": .string(fa?.tags.joined(separator: ",") ?? "")]
        }
        switch fmt {
        case "json": return (["root": .string(tree.root), "proposal": .string(prop.label), "naming": prop.naming?.json ?? [:], "files": .array(rows)] as JSON).pretty
        case "csv": return CSV.table(["id", "from", "to", "changed", "size", "kind", "engine", "reason", "tags"], rows)
        case "md":
            let ch = rows.filter { $0["changed"].flag == true }
            return (["# Nestora dry-run report", "", "- Folder: `\(tree.root)`", "- Proposal: **\(prop.label)**", "- Naming: \(prop.naming?.preset ?? "default")", "- \(ch.count) of \(rows.count) files change; nothing has been moved.", "", "| From | To | Why |", "|---|---|---|"]
                + ch.map { "| `\($0["from"].text)` | `\($0["to"].text)` | \($0["reason"].text.replacingOccurrences(of: "|", with: "/")) |" }).joined(separator: "\n") + "\n"
        default: throw NestoraError(.invalid, "Unknown report format '\(fmt)'. Use md, csv or json.")
        }
    }
}

/// Notices new or changed files using native macOS FSEvents with coalesced quiet-period debounce. It never auto-starts a tidy.
public final class Watcher: @unchecked Sendable {
    public let root: String
    /// Quiet-period debounce interval in seconds (default 15s for live watching; callers/tests can pass smaller values).
    public let every: TimeInterval
    private let lock = NSLock()
    private var last: [String: Int]
    private var callback: (@Sendable (Change) -> Void)?
    private var pendingPaths: Set<String> = []
    private var mustRescan = false
    private var debounceWork: DispatchWorkItem?
    private var _isWatching = false
    private let queue = DispatchQueue(label: "nestora.fsevents.watcher", qos: .utility)
    #if canImport(CoreServices)
    private var stream: FSEventStreamRef?
    public var backend: String { "FSEvents" }
    #else
    private var timer: DispatchSourceTimer?
    public var backend: String { "Poll" }
    #endif

    public var isWatching: Bool { lock.lock(); defer { lock.unlock() }; return _isWatching }

    public init(_ root: String, every: TimeInterval = 15) {
        self.root = FS.resolve(root)
        self.every = max(0.05, every)
        self.last = Watcher.snapshot(self.root)
    }

    deinit { stop() }

    static func snapshot(_ root: String) -> [String: Int] {
        var o: [String: Int] = [:]
        let c = ScanConfig(), ig = Scanner.readIgnore(root)
        try? FS.walk(root) { dir, dn, fn in
            dn = dn.filter { !c.skipDir($0) && !ScanConfig.ignored(ig, joinPath(dir, $0), isDir: true) && !FS.isLink(root + "/" + joinPath(dir, $0)) && Projects.bundleSuffix($0).isEmpty }
            for f in fn where !c.skipFile(f) {
                let r = joinPath(dir, f)
                if !ScanConfig.ignored(ig, r), let s = FS.lstat(root + "/" + r) { o[r] = s.mtimeNs ^ s.size }
            }
        }
        return o
    }

    public struct Change: Sendable {
        public let added: [String], changed: [String], removed: [String]
        public var isEmpty: Bool { added.isEmpty && changed.isEmpty && removed.isEmpty }
    }

    public func poll() -> Change {
        let now = Watcher.snapshot(root)
        lock.lock()
        let old = last
        last = now
        lock.unlock()
        return Change(
            added: pySorted(now.keys.filter { old[$0] == nil }),
            changed: pySorted(now.keys.filter { old[$0] != nil && old[$0] != now[$0] }),
            removed: pySorted(old.keys.filter { now[$0] == nil })
        )
    }

    private func diffCoalesced(paths: Set<String>, fullRescan: Bool) -> Change {
        if fullRescan || paths.count > 256 { return poll() }
        let c = ScanConfig(), ig = Scanner.readIgnore(root)
        var added: [String] = [], changed: [String] = [], removed: [String] = []
        lock.lock()
        var current = last
        lock.unlock()
        let prefix = root.hasSuffix("/") ? root : root + "/"
        for raw in paths {
            let resolved = FS.resolve(raw)
            guard resolved == root || resolved.hasPrefix(prefix) else { continue }
            let rel = resolved == root ? "" : String(resolved.dropFirst(prefix.count))
            if rel.isEmpty { return poll() }
            if let st = FS.lstat(resolved), st.isDir {
                return poll()
            }
            let parts = rel.split(separator: "/").map(String.init)
            if parts.dropLast().contains(where: { c.skipDir($0) || !Projects.bundleSuffix($0).isEmpty }) { continue }
            if let fname = parts.last, c.skipFile(fname) { continue }
            if ScanConfig.ignored(ig, rel) { continue }
            if let st = FS.lstat(resolved), st.isFile, !st.isLink {
                let sig = st.mtimeNs ^ st.size
                if let prev = current[rel] {
                    if prev != sig { current[rel] = sig; changed.append(rel) }
                } else {
                    current[rel] = sig; added.append(rel)
                }
            } else {
                if current.removeValue(forKey: rel) != nil { removed.append(rel) }
                let dirPrefix = rel + "/"
                for k in Array(current.keys) where k.hasPrefix(dirPrefix) {
                    current.removeValue(forKey: k); removed.append(k)
                }
            }
        }
        lock.lock()
        last = current
        lock.unlock()
        return Change(added: pySorted(Array(Set(added))), changed: pySorted(Array(Set(changed))), removed: pySorted(Array(Set(removed))))
    }

    fileprivate func recordEvents(paths: [String], rescan: Bool) {
        lock.lock()
        guard _isWatching else { lock.unlock(); return }
        if rescan { mustRescan = true } else { pendingPaths.formUnion(paths) }
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushPending() }
        debounceWork = work
        let delay = every
        lock.unlock()
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func flushPending() {
        lock.lock()
        guard _isWatching else { lock.unlock(); return }
        let paths = pendingPaths
        let rescan = mustRescan
        let cb = callback
        pendingPaths.removeAll()
        mustRescan = false
        debounceWork = nil
        lock.unlock()
        guard let cb, rescan || !paths.isEmpty else { return }
        let change = diffCoalesced(paths: paths, fullRescan: rescan)
        if !change.isEmpty { cb(change) }
    }

    public func start(_ f: @escaping @Sendable (Change) -> Void) {
        stop()
        lock.lock()
        callback = f
        _isWatching = true
        pendingPaths.removeAll()
        mustRescan = false
        lock.unlock()

        #if canImport(CoreServices)
        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let pathsToWatch = [root] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagUseCFTypes
        )
        let latency = min(0.5, every / 2.0)
        guard let s = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, numEvents, eventPaths, eventFlags, _ in
                guard let info else { return }
                let watcher = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
                let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
                let rawPaths = (cfArray as? [String]) ?? []
                var needsFull = false
                for i in 0..<numEvents {
                    let fl = eventFlags[i]
                    if (fl & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)) != 0 {
                        needsFull = true
                    }
                }
                watcher.recordEvents(paths: rawPaths, rescan: needsFull)
            },
            &ctx,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            lock.lock(); _isWatching = false; callback = nil; lock.unlock()
            return
        }
        FSEventStreamSetDispatchQueue(s, queue)
        if FSEventStreamStart(s) {
            lock.lock(); stream = s; lock.unlock()
        } else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            lock.lock(); _isWatching = false; callback = nil; lock.unlock()
        }
        #else
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + every, repeating: every)
        t.setEventHandler { [weak self] in if let c = self?.poll(), !c.isEmpty { f(c) } }
        t.resume()
        lock.lock(); timer = t; lock.unlock()
        #endif
    }

    public func stop() {
        lock.lock()
        _isWatching = false
        callback = nil
        debounceWork?.cancel()
        debounceWork = nil
        pendingPaths.removeAll()
        mustRescan = false
        #if canImport(CoreServices)
        let s = stream
        stream = nil
        #else
        let t = timer
        timer = nil
        #endif
        lock.unlock()

        #if canImport(CoreServices)
        if let s {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        #else
        t?.cancel()
        #endif
    }
}
