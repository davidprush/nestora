// The editable rule pack: a small, checked subset of YAML. Rules are only ever simulated into a plan.
import Foundation

enum YAML {
    private struct Line { var indent: Int, text: String }
    static func parse(_ s: String) throws -> JSON {
        var lines: [Line] = [], open = 0
        for raw in s.components(separatedBy: "\n") {
            if raw.contains("\t") { throw NestoraError(.invalid, "Rule packs use spaces, not tabs.") }
            let t = strip(raw)
            if t.trimmed.isEmpty { continue }
            // A flow list may run over several lines.
            if open > 0 { lines[lines.count - 1].text += " " + t.trimmed } else { lines.append(Line(indent: t.prefix { $0 == " " }.count, text: t.trimmed)) }
            open += t.filter { "[{".contains($0) }.count - t.filter { "]}".contains($0) }.count
        }
        var i = 0
        let v = try block(lines, &i, 0)
        if i < lines.count { throw bad(lines[i].text) }
        return v
    }
    private static func bad(_ t: String) -> NestoraError { NestoraError(.invalid, "The rule pack is not valid near '\(t.cprefix(50))'.") }
    private static func strip(_ l: String) -> String {
        var q: Character?, prev: Character = " ", out = ""
        for c in l { if let k = q { if c == k { q = nil } } else if c == "\"" || c == "'" { q = c } else if c == "#", prev == " " { break }; out.append(c); prev = c }
        return out.rstrip(" \r")
    }
    private static let key = Rx(#"^("[^"]*"|'[^']*'|[\w .-]+?):(?:\s+(.*))?$"#)
    private static func block(_ l: [Line], _ i: inout Int, _ min: Int) throws -> JSON {
        guard i < l.count, l[i].indent >= min else { return .null }
        let ind = l[i].indent
        if l[i].text == "-" || l[i].text.hasPrefix("- ") {
            var out: [JSON] = []
            while i < l.count, l[i].indent == ind, l[i].text == "-" || l[i].text.hasPrefix("- ") {
                let rest = String(l[i].text.dropFirst()).lstrip(" ")
                if rest.isEmpty { i += 1; out.append(try block(l, &i, ind + 1)); continue }
                if key.test(rest), !rest.hasPrefix("{"), !rest.hasPrefix("[") {
                    var sub = l, col = ind + (l[i].text.count - rest.count)
                    sub[i] = Line(indent: col, text: rest); col = ind + 1
                    out.append(try block(sub, &i, col))
                } else { out.append(try flow(rest)); i += 1 }
            }
            return .array(out)
        }
        var o: JSON = [:]
        while i < l.count, l[i].indent == ind {
            guard let m = key.match(l[i].text) else { throw bad(l[i].text) }
            let k = m[1]!.strip("\"'"), v = m[2] ?? ""
            i += 1
            if !o[k].isNull { throw NestoraError(.invalid, "The rule pack names '\(k)' twice in one place.") }
            if !v.isEmpty { o[k] = try flow(v) } else {
                let list = i < l.count && l[i].indent == ind && l[i].text.hasPrefix("-")
                o[k] = try block(l, &i, list ? ind : ind + 1)
            }
        }
        if i < l.count, l[i].indent > ind { throw bad(l[i].text) }
        return o
    }
    private static func flow(_ s: String) throws -> JSON {
        var c = Array(s), i = 0
        c.append(" ")
        func ws() { while i < c.count, c[i] == " " { i += 1 } }
        func scalar(_ stop: String) -> JSON {
            ws()
            if c[i] == "\"" || c[i] == "'" { let q = c[i]; i += 1; var t = ""; while i < c.count, c[i] != q { t.append(c[i]); i += 1 }; i += 1; return .string(t) }
            var t = ""
            while i < c.count, !stop.contains(c[i]) { t.append(c[i]); i += 1 }
            t = t.trimmed
            switch t { case "true": return true; case "false": return false; case "null", "~", "": return .null; default: return Int(t).map { .int($0) } ?? Double(t).map { .double($0) } ?? .string(t) }
        }
        func value(_ stop: String) throws -> JSON {
            ws()
            if c[i] == "[" {
                i += 1; var a: [JSON] = []
                while true { ws(); guard i < c.count else { throw bad(s) }; if c[i] == "]" { i += 1; return .array(a) }; if c[i] == "," { i += 1; continue }; a.append(try value(",]")) }
            }
            if c[i] == "{" {
                i += 1; var o: JSON = [:]
                while true {
                    ws(); guard i < c.count else { throw bad(s) }
                    if c[i] == "}" { i += 1; return o }; if c[i] == "," { i += 1; continue }
                    let k = scalar(":").text; ws(); guard i < c.count, c[i] == ":" else { throw bad(s) }
                    i += 1; o[k] = try value(",}")
                }
            }
            return scalar(stop)
        }
        let v = try value("")
        ws()
        if i < c.count { throw bad(s) }
        return v
    }
}

public struct RulePack {
    struct Rule { let name: String, any: Bool, filters: [(not: Bool, key: String, arg: JSON)], folder: String? }
    public let label: String
    let rules: [Rule]
    static let filters = ["extension", "name", "lastmodified", "created", "size"]
    public static var userPath: String { AppPaths.config + "/rules.yaml" }
    /// The built-in pack is used until a pack of your own is saved in Settings.
    public static func load(_ path: String? = nil) throws -> RulePack {
        guard let p = path, !p.isEmpty else { return try RulePack(defaultText, name: "default") }
        guard let t = FS.text(FS.resolve(p)) else { throw NestoraError(.missing, "The rule pack could not be read. Fix its path, or leave it empty for the built-in pack.") }
        return try RulePack(t, name: p.baseName)
    }
    public init(_ text: String, name: String) throws {
        func no(_ m: String) -> NestoraError { NestoraError(.invalid, m) }
        func single(_ j: JSON) throws -> (String, JSON) {
            if let s = j.str { return (s.trimmed, .null) }
            guard j.obj.count == 1, let e = j.obj.first else { throw no("Use one filter or action per entry.") }
            return (e.key.trimmed, e.value)
        }
        let list = try YAML.parse(text)["rules"].arr
        if list.isEmpty { throw no("A rule pack needs a non-empty 'rules:' list.") }
        var seen = Set<String>(), out: [Rule] = []
        for r in list {
            let n = r["name"].text
            if n.isEmpty { throw no("Every rule needs a name.") }
            if !seen.insert(n).inserted { throw no("The rule name '\(n)' is used twice.") }
            if !r["locations"].isNull { throw no("Rule '\(n)': remove 'locations'. Rules always work on the folder being organised.") }
            var fs: [(Bool, String, JSON)] = [], folder: String?, acts = 0
            for f in r["filters"].arr {
                let (k, v) = try single(f), not = k.lowercased().hasPrefix("not "), b = not ? String(k.dropFirst(4)).trimmed : k
                if !RulePack.filters.contains(b) { throw no("Rule '\(n)': the filter '\(b)' is not allowed. Allowed: \(RulePack.filters.joined(separator: ", ")).") }
                fs.append((not, b, v))
            }
            for a in r["actions"].arr {
                let (k, v) = try single(a)
                acts += 1
                if k == "echo" { continue }
                if k != "move" { throw no("Rule '\(n)': the action '\(k)' is not allowed. Rules only move (into a plan) or echo.") }
                let d = v.str ?? v["dest"].text
                if d.isEmpty || !d.hasSuffix("/") || d.hasPrefix("/") || d.hasPrefix("~") || d.contains("{") || d.split(separator: "/").contains("..") { throw no("Rule '\(n)': 'move' needs a plain folder inside the organised folder, ending in / (for example Documents/).") }
                folder = d.strip("/")
            }
            if acts == 0 { throw no("Rule '\(n)' has no actions.") }
            if r["enabled"].flag ?? true { out.append(Rule(name: n, any: r["filter_mode"].text == "any", filters: fs, folder: folder)) }
        }
        rules = out; label = "\(name) \(Hash.sha256(text).cprefix(12))"
    }
    private static let sizeRx = Rx(#"^\s*(>=|<=|>|<|==|=)?\s*([\d.]+)\s*([kmgt]?i?b?)\s*$"#, Rx.i)
    private static func test(_ k: String, _ a: JSON, _ r: IndexRow, _ now: Double) -> Bool {
        let list = a.arr.isEmpty ? (a.isNull ? [] : [UserRule.text(a)]) : a.arr.map(UserRule.text)
        switch k {
        case "extension": return list.isEmpty ? !r.ext.isEmpty : list.flatMap { $0.split(separator: ",").map { String($0).trimmed.lowercased().lstrip(".") } }.contains(r.ext)
        case "name":
            let ext = r.ext.isEmpty ? "" : "." + r.ext, stem = r.name.lowercased().hasSuffix(ext) ? String(r.name.dropLast(ext.count)) : r.name
            if a.isObject {
                let cs = a["case_sensitive"].flag ?? true, s = cs ? stem : stem.lowercased()
                func any(_ k: String, _ f: (String) -> Bool) -> Bool { let v = a[k].arr.isEmpty ? (a[k].str.map { [$0] } ?? []) : a[k].strings; return v.isEmpty || v.contains { f(cs ? $0 : $0.lowercased()) } }
                return any("startswith") { s.hasPrefix($0) } && any("contains") { s.contains($0) } && any("endswith") { s.hasSuffix($0) }
            }
            return list.isEmpty || list.contains { globMatch(stem, $0) }
        case "size":
            return list.flatMap { $0.split(separator: ",").map(String.init) }.allSatisfy { t in
                guard let m = sizeRx.match(t), let v = try? UserRule.size(.string(m[2]! + (m[3] ?? ""))) else { return false }
                let s = Double(r.size)
                switch m[1] ?? "=" { case ">": return s > v; case "<": return s < v; case ">=": return s >= v; case "<=": return s <= v; default: return s == v }
            }
        default:
            let u = ["years": 31_557_600.0, "months": 2_629_800, "weeks": 604_800, "days": 86_400, "hours": 3600, "minutes": 60, "seconds": 1].reduce(0) { $0 + $1.value * (a[$1.key].num ?? 0) }
            let older = (now - Double(r.mtimeNs) / 1e9) >= u
            return a["mode"].str == "newer" ? !older : older
        }
    }
    func match(_ r: IndexRow, _ now: Double) -> Rule? {
        rules.first { x in
            if x.folder == nil { return false }
            if x.filters.isEmpty { return true }
            let t = { (f: (not: Bool, key: String, arg: JSON)) in RulePack.test(f.key, f.arg, r, now) != f.not }
            return x.any ? x.filters.contains(where: t) : x.filters.allSatisfy(t)
        }
    }
    public static let defaultText = """
    # Nestora rule pack. Rules only build a plan for review; nothing moves until you apply it.
    # Filters: extension, name, size, lastmodified, created. Actions: move (a folder ending in /) and echo.
    # Identical files are found separately. Files that match nothing stay where they are.
    rules:
      - name: type-Documents
        filters:
          - extension: [pdf, doc, docx, odt, rtf, txt, md, markdown, rst, tex, pages, epub, mobi, org, log, nfo]
        actions:
          - move: {dest: "Documents/", on_conflict: rename_new}
      - name: type-Spreadsheets
        filters:
          - extension: [xls, xlsx, xlsm, ods, csv, tsv, numbers]
        actions:
          - move: {dest: "Spreadsheets/", on_conflict: rename_new}
      - name: type-Presentations
        filters:
          - extension: [ppt, pptx, pps, ppsx, odp, key]
        actions:
          - move: {dest: "Presentations/", on_conflict: rename_new}
      - name: type-Images
        filters:
          - extension: [jpg, jpeg, png, gif, bmp, tif, tiff, webp, heic, heif, svg, ico, raw, cr2, cr3, nef, arw, dng, psd, ai, eps]
        actions:
          - move: {dest: "Images/", on_conflict: rename_new}
      - name: type-Audio
        filters:
          - extension: [mp3, m4a, aac, wav, flac, ogg, oga, opus, aif, aiff, wma, mid, midi, caf]
        actions:
          - move: {dest: "Audio/", on_conflict: rename_new}
      - name: type-Video
        filters:
          - extension: [mp4, m4v, mov, avi, mkv, webm, wmv, flv, mpg, mpeg, 3gp, mts]
        actions:
          - move: {dest: "Video/", on_conflict: rename_new}
      - name: type-Archives
        filters:
          - extension: [zip, tar, gz, tgz, bz2, tbz, xz, txz, 7z, rar, dmg, iso, pkg, zst, lz, lzma, cab, jar]
        actions:
          - move: {dest: "Archives/", on_conflict: rename_new}
      - name: type-Code
        filters:
          - extension: [py, pyi, ipynb, js, mjs, cjs, ts, tsx, jsx, java, kt, swift, c, h, cc, cpp, hpp, cs, go, rs, rb, php, sh,
                        bash, zsh, fish, ps1, sql, r, pl, lua, dart, html, htm, css, scss, sass, less, json, yaml, yml, toml,
                        ini, cfg, xml, plist, vue, svelte]
        actions:
          - move: {dest: "Code/", on_conflict: rename_new}
    """
}
