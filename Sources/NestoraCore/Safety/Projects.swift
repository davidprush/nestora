// Projects, vaults and bundles are kept whole: found by their marker files, locked, never split or renamed inside.
import Foundation

public let stateDir = ".dirlume"          // the baseline's folder name, so existing plans, journals and undo keep working

public struct Unit {
    public let rel: String, name: String, markers: [String], kind: String, files: Int, size: Int, extCounts: Counter, readme: String
    var brief: JSON {
        ["markers": .strs(markers), "kind": .string(kind), "files": .int(files),
         "file_types": .string(extCounts.mostCommon.prefix(8).map { "\($0.0.isEmpty ? "none" : $0.0) \($0.1)" }.joined(separator: ", ")), "readme": .string(readme)]
    }
}

public enum Projects {
    static let fileMarkers: [(String, String)] = [
        ("package.json", "node"), ("pyproject.toml", "python"), ("setup.py", "python"), ("setup.cfg", "python"), ("Cargo.toml", "rust"),
        ("go.mod", "go"), ("Gemfile", "ruby"), ("pom.xml", "java"), ("build.gradle", "java"), ("build.gradle.kts", "java"),
        ("settings.gradle", "java"), ("composer.json", "php"), ("CMakeLists.txt", "c/c++"), ("meson.build", "c/c++"), ("Package.swift", "swift"),
        ("pubspec.yaml", "dart"), ("mix.exs", "elixir"), ("deno.json", "deno"), ("Project.toml", "julia"), ("stack.yaml", "haskell"),
        ("dune-project", "ocaml"), ("Podfile", "ios"), ("WORKSPACE", "bazel"), ("MODULE.bazel", "bazel"), ("flake.nix", "nix"),
    ]
    static let dirMarkers = [(".git", "git"), (".hg", "mercurial"), (".svn", "svn")]
    static let suffixMarkers = [(".xcodeproj", "xcode"), (".xcworkspace", "xcode"), (".sln", ".net"), (".csproj", ".net"), (".fsproj", ".net"), (".Rproj", "r"), (".uvprojx", "embedded")]
    static let userMarker = ".dirlume-unit"
    static let codeExt = Set("py js ts tsx jsx mjs cjs rs go rb java kt kts swift m mm c h cc cpp hpp cs fs php dart ex exs jl hs ml scala sh zsh bash lua r sql toml yaml yml json lock gradle xml plist pbxproj xcconfig storyboard html css scss vue svelte ipynb cmake mk makefile dockerfile nix proto".split(separator: " ").map(String.init))
    static let docExt = Set("pdf md markdown txt doc docx odt rtf tex bib pages key ppt pptx xls xlsx csv epub html".split(separator: " ").map(String.init))
    static let skipInUnit = Set([".git", ".hg", ".svn", "node_modules", ".venv", "venv", "__pycache__", "target", "build", "dist", ".build", "DerivedData", "Pods", ".gradle", ".idea", ".tox", ".mypy_cache", ".pytest_cache", ".ruff_cache", stateDir])
    static let bundleSuffixes = [".app", ".photoslibrary", ".fcpbundle", ".logicx", ".band", ".pages", ".numbers", ".key", ".rtfd"]
    static let vaultMarker = ".obsidian"

    static func markers(in path: String) -> [String] {
        guard let es = FS.list(path) else { return [] }
        var out = Set<String>(), tex = false, bib = false
        for e in es {
            if let d = dirMarkers.first(where: { $0.0 == e.name }), !e.isLink { out.insert(d.1) } else if let f = fileMarkers.first(where: { $0.0 == e.name }), e.isFile, !e.isLink { out.insert(f.1) } else if e.name == userMarker { out.insert("user") } else {
                for s in suffixMarkers where e.name.hasSuffix(s.0) { out.insert(s.1) }
            }
            if e.isFile, !e.isLink { let l = e.name.lowercased(); tex = tex || l.hasSuffix(".tex"); bib = bib || l.hasSuffix(".bib") }
        }
        if tex && bib { out.insert("latex") }
        return pySorted(out)
    }
    static func classify(_ markers: [String], _ exts: Counter) -> String {
        let total = Double(max(1, exts.total))
        let code = Double(exts.counts.filter { codeExt.contains($0.key) && !["html", "json", "csv"].contains($0.key) }.values.reduce(0, +))
        let docs = Double(exts.counts.filter { docExt.contains($0.key) }.values.reduce(0, +))
        let hasCode = markers.contains { $0 != "user" && $0 != "latex" }
        if hasCode, code / total >= 0.3, code >= docs * 0.5 { return "code" }
        if !hasCode, markers.contains("latex") || markers.contains("user"), docs / total >= 0.5 { return "research" }
        return hasCode && code >= 1 && docs == 0 ? "code" : "mixed"
    }
    public static func detectUnits(_ root: String, skip: Set<String> = []) -> [Unit] {
        var units: [Unit] = []
        FS.walk(root) { rel, dirs, _ in
            dirs = dirs.filter { d in
                if skip.contains(d) || skipInUnit.contains(d) { return false }
                let r = joinPath(rel, d), p = root + "/" + r
                if FS.isLink(p) { return false }
                let mk = markers(in: p)
                if mk.isEmpty { return true }
                var files = 0, size = 0, exts = Counter()
                FS.walk(p) { sub, ds, fs in
                    ds = ds.filter { !skipInUnit.contains($0) && !$0.hasSuffix(".xcodeproj") && !$0.hasSuffix(".xcworkspace") }
                    for n in fs {
                        files += 1
                        exts.add(n.strip(".").contains(".") ? n.rpart(".").tail.lowercased() : n.lowercased())
                        size += FS.lstat(joinPath(p, sub, n))?.size ?? 0
                    }
                }
                var readme = ""
                for n in ["README.md", "README", "README.txt", "readme.md", "README.rst"] where readme.isEmpty {
                    if FS.lstat(p + "/" + n)?.isFile == true, let d = FS.read(p + "/" + n, limit: 1200) { readme = String(decoding: d, as: UTF8.self).compacted.cprefix(600) }
                }
                units.append(Unit(rel: r, name: d, markers: mk, kind: classify(mk, exts), files: files, size: size, extCounts: exts, readme: readme))
                return false
            }
        }
        return units
    }
    /// A fingerprint of everything inside a folder: path, type, size and modification time.
    public static func digest(_ path: String) -> (sha: String, files: Int, size: Int) {
        var rows: [String] = [], size = 0
        FS.walk(path) { rel, dirs, files in
            for n in files + dirs.filter({ FS.isLink(joinPath(path, rel, $0)) }) {
                guard let st = FS.lstat(joinPath(path, rel, n)) else { continue }
                rows.append("\(rel.isEmpty ? "." : rel)/\(n)\0\(st.isLink ? "l" : "f")\0\(st.size)\0\(st.mtimeNs)")
                size += st.size
            }
        }
        var h = SHA()
        for r in pySorted(rows) { h.update(Data((r + "\n").utf8)) }
        return (h.hex(), rows.count, size)
    }
    static func bundleSuffix(_ name: String) -> String {
        let low = name.lowercased()
        return bundleSuffixes.first { low.hasSuffix($0) && low.count > $0.count } ?? ""
    }
    static let protected: [String] = {
        var out: [String] = []
        for m in [".git", "package.json", "pyproject.toml", "setup.py", "Cargo.toml", "go.mod", "Gemfile", "*.xcodeproj", "*.xcworkspace", "Package.swift", ".venv", "node_modules", ".obsidian"]
            + dirMarkers.map(\.0) + fileMarkers.map(\.0) + suffixMarkers.map({ "*" + $0.0 }) + [userMarker] where !out.contains(m) { out.append(m) }
        return out
    }()
}

public struct Lock {
    public let src: String, kind: String, markers: [String]
    public var items = 0
    static let labels = ["project": "project folder", "vault": "Obsidian vault", "bundle": "macOS bundle (one file, never opened)"]
    public var reason: String { "\(Lock.labels[kind] ?? kind) (\(markers.joined(separator: ", "))): locked, never moved, trashed, written into or split" }
    var json: JSON { ["src": .string(src), "kind": .string(kind), "markers": .strs(markers), "items": .int(items), "reason": .string(reason)] }
}

/// Answers "is this path locked?". A marker directly in the chosen folder does not lock the whole folder: only nested
/// projects, vaults and bundles are locked.
public final class Protector {
    let root: String, markers: [String]
    private var seen: [String: Lock?] = [:]
    public private(set) var locks: [String: Lock] = [:]
    let rootLock: Lock?
    public init(_ root: String, extra: [String]? = nil) {
        self.root = root
        let more = extra ?? Settings()["protect.markers"].strings
        markers = Projects.protected + more.map(\.trimmed).filter { !$0.isEmpty && !$0.contains("/") && !Projects.protected.contains($0) }
        let b = Projects.bundleSuffix(root.baseName)
        rootLock = !b.isEmpty && FS.isDir(root) ? Lock(src: "", kind: "bundle", markers: [b]) : nil
    }
    func dirLock(_ rel: String) -> Lock? {
        if let s = seen[rel] { return s }
        var lock: Lock?
        let p = root + "/" + rel
        if !rel.isEmpty, !rel.isUnder(stateDir), let st = FS.lstat(p), st.isDir {
            let b = Projects.bundleSuffix(rel.baseName)
            if !b.isEmpty { lock = Lock(src: rel, kind: "bundle", markers: [b]) } else if let names = FS.list(p)?.map(\.name) {
                let set = Set(names)
                let hits = markers.filter { m in m.contains(where: { "*?[".contains($0) }) ? names.contains { globMatch($0, m) } : set.contains(m) }
                if !hits.isEmpty { lock = Lock(src: rel, kind: hits.contains(Projects.vaultMarker) ? "vault" : "project", markers: hits) }
            }
        }
        seen[rel] = .some(lock)
        return lock
    }
    public func lock(for rel: String) -> Lock? {
        if let rootLock { return rootLock }
        for p in rel.pathPrefixes { if let l = dirLock(p) { return l } }
        return nil
    }
    private struct Found: Error { let lock: Lock }
    func lockInside(_ rel: String) -> Lock? {
        let base = root + "/" + rel
        guard let st = FS.lstat(base), st.isDir else { return nil }
        do {
            try FS.walk(base) { sub, dirs, _ in
                dirs = try dirs.filter { d in
                    if d == stateDir || FS.isLink(joinPath(base, sub, d)) { return false }
                    if let l = dirLock(joinPath(rel, sub, d)) { throw Found(lock: l) }
                    return true
                }
            }
        } catch { return (error as? Found)?.lock }
        return nil
    }
    public func blocks(_ src: String, _ dst: String? = nil, isDir: Bool? = nil) -> Lock? {
        if let l = lock(for: src) { return l }
        if isDir ?? FS.isDir(root + "/" + src), let l = lockInside(src) { return l }
        if let dst, !dst.parentRel.isEmpty { return lock(for: dst.parentRel) }
        return nil
    }
    func findAll() {
        if let rootLock { note(rootLock, 0); return }
        FS.walk(root) { rel, dirs, _ in
            dirs = dirs.filter { d in
                let r = joinPath(rel, d)
                if d == stateDir || FS.isLink(root + "/" + r) { return false }
                if let l = dirLock(r) { note(l, 0); return false }
                return true
            }
        }
    }
    func note(_ l: Lock, _ n: Int = 1) { locks[l.src, default: l].items += n }
    var report: [JSON] { pySorted(locks.keys).map { locks[$0]!.json } }

    /// Remove every item that touches a locked folder and list the locks in the plan's report.
    @discardableResult
    public static func lockPlan(_ plan: ReviewPlan) -> Int {
        let prot = Protector(plan.root)
        var keep: [PlanItem] = [], removed = 0
        for it in plan.items {
            let dst: String? = it.deletes ? nil : (it.dest.isEmpty ? it.target : it.dest)
            if let l = prot.blocks(it.src, dst, isDir: it.kind == "unit" || it.kind == "dir") { prot.note(l); removed += 1 } else { keep.append(it) }
        }
        prot.findAll()
        if removed > 0 { plan.items = keep; plan.hash = "" }
        var have: [String: JSON] = [:]
        for d in plan.report["protected"].arr { have[d["src"].text] = d }
        for d in prot.report {
            let k = d["src"].text
            if var h = have[k] { h["items"] = .int((h["items"].int ?? 0) + (d["items"].int ?? 0)); have[k] = h } else { have[k] = d }
        }
        if !have.isEmpty { plan.report["protected"] = .array(pySorted(have.keys).map { have[$0]! }) }
        return removed
    }
}
