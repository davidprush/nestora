// PARA destinations: the built-in five folders, or the top folders of a vault read (never written) from disk.
import Foundation

public struct ParaTargets {
    static let inboxName = "00 Inbox"
    static let skeletonNames = [inboxName, "01 Projects", "02 Areas", "03 Resources", "04 Archives"]
    public var buckets: [String], subfolders: [String: [String]] = [:], source = "skeleton", vault = ""
    static var skeleton: ParaTargets { ParaTargets(buckets: skeletonNames, subfolders: Dictionary(uniqueKeysWithValues: skeletonNames.map { ($0, []) })) }
    var inbox: String { buckets.first { Para.category($0) == "Inbox" } ?? ParaTargets.inboxName }
    var known: Set<String> { Set(buckets + subfolders.flatMap { b, s in s.map { "\(b)/\($0)" } }) }
    func bucket(for value: String) -> String? {
        let v = value.trimmed.strip("/")
        if v.isEmpty { return nil }
        if let b = buckets.first(where: { $0.lowercased() == v.lowercased() }) { return b }
        let c = Para.category(v)
        return c.isEmpty ? nil : buckets.first { Para.category($0) == c }
    }
    var fingerprint: String { Hash.sha256(pySorted(known).joined(separator: "\n")).cprefix(16) }
    var json: JSON { ["buckets": .strs(buckets), "subfolders": .object(subfolders.mapValues { .strs($0) }), "source": .string(source), "vault": .string(vault)] }
    init(buckets: [String], subfolders: [String: [String]] = [:], source: String = "skeleton", vault: String = "") { self.buckets = buckets; self.subfolders = subfolders; self.source = source; self.vault = vault }
    init(json j: JSON) {
        let b = j["buckets"].strings
        self.init(buckets: b.isEmpty ? ParaTargets.skeletonNames : b, subfolders: j["subfolders"].obj.mapValues(\.strings), source: j["source"].str ?? "skeleton", vault: j["vault"].text)
    }
    static func load(_ vault: String) throws -> ParaTargets {
        if vault.isEmpty { return skeleton }
        let root = FS.resolve(vault), skip: Set = ["Files", "attachments", "Attachments", "templates", "Templates"]
        guard FS.isDir(root) else { throw NestoraError(.missing, "PARA vault folder not found. Set it to an existing folder or leave it empty.") }
        func dirs(_ p: String) -> [String] { pySorted((FS.list(p) ?? []).filter { $0.isDir && !$0.isLink && !$0.name.hasPrefix(".") && !skip.contains($0.name) }.map(\.name)) }
        var t = ParaTargets(buckets: [], source: "vault", vault: root)
        for n in dirs(root) where !Para.category(n).isEmpty { t.buckets.append(n); t.subfolders[n] = dirs(root + "/" + n) }
        if !t.buckets.contains(where: { Para.category($0) == "Inbox" }) { t.buckets.insert(inboxName, at: 0); t.subfolders[inboxName] = [] }
        if t.buckets.count < 2 { throw NestoraError(.missing, "No PARA folders (Projects, Areas, Resources, Archives) found in the vault.") }
        t.buckets.sort { (Para.category($0) == "Inbox" ? 0 : 1, $0.lowercased()) < (Para.category($1) == "Inbox" ? 0 : 1, $1.lowercased()) }
        return t
    }
}

enum Para {
    static let maxName = 120, maxFolder = 60, maxDepth = 2
    private static let allowed = Rx(#"^[\w .,()&+'@#-]+$"#), slashes = Rx(#"[/\\:]+"#), odd = Rx(#"[^\w .,()&+'@#-]+"#), dashes = Rx("-{2,}")
    static func category(_ f: String) -> String {
        let l = f.lowercased()
        return ["Inbox", "Projects", "Areas", "Resources", "Archives"].first { l.contains($0.lowercased().rstrip("s")) } ?? ""
    }
    static func nameIssues(_ n: String, ext: String = "") -> [String] {
        if n.trimmed.isEmpty { return ["empty name"] }
        var o: [String] = []
        if n.contains(where: { "/\\:".contains($0) }) { o.append("no path separators (/ \\ :)") }
        if n.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) { o.append("no control characters") }
        if n.clen > maxName { o.append("at most \(maxName) characters") }
        if n.utf8.count > 255 { o.append("at most 255 bytes") }
        if ".  -".contains(n.first!) || n.hasSuffix(" ") || n.hasSuffix(".") { o.append("must not start with '.', ' ' or '-' or end with ' ' or '.'") }
        if Naming.reserved.contains((n.contains(".") ? n.rpart(".").head : n).uppercased()) { o.append("reserved device name") }
        if o.isEmpty, !allowed.test(n) { o.append("use letters, digits, space and - _ . , ( ) & + ' @ #") }
        if !ext.isEmpty, !n.lowercased().hasSuffix("." + ext.lowercased()) { o.append("keep the extension .\(ext)") }
        return o
    }
    static func folderIssues(_ n: String) -> [String] {
        if n.trimmed.isEmpty { return ["empty folder name"] }
        var o: [String] = []
        if n.contains(where: { "/\\:".contains($0) }) || n == "." || n == ".." { o.append("one folder level, no path separators") }
        if n.clen > maxFolder { o.append("at most \(maxFolder) characters") }
        if n.hasPrefix(".") || n.hasPrefix(" ") || n.hasSuffix(" ") || n.hasSuffix(".") { o.append("must not start with '.' or ' ' or end with ' ' or '.'") }
        if o.isEmpty, !allowed.test(n) { o.append("use letters, digits, space and - _ . , ( ) & + ' @ #") }
        return o
    }
    static func cleanName(_ text: String, ext: String) -> String {
        var t = text.precomposedStringWithCanonicalMapping.trimmed
        if !ext.isEmpty, t.lowercased().hasSuffix("." + ext.lowercased()) { t = String(t.dropLast(ext.count + 1)) }
        t = dashes.sub(odd.sub(slashes.sub(t, "-"), "-"), "-").strip(" .-")
        let tail = ext.isEmpty ? "" : "." + ext
        t = t.cprefix(max(1, maxName - tail.clen)).rstrip(" .-")
        return (t.isEmpty ? "file" : t) + tail
    }
    static func cleanFolder(_ text: String) -> String {
        odd.sub(slashes.sub(text.precomposedStringWithCanonicalMapping, " "), " ").compacted.strip(" .").cprefix(maxFolder).rstrip(" .")
    }
    static func validate(_ t: ParaTargets, _ bucket: String, _ sub: String = "") throws -> (String, String) {
        func bad(_ m: String) -> NestoraError { NestoraError(.invalid, m) }
        guard let b = t.bucket(for: bucket) else { throw bad("Unknown PARA folder '\(bucket)'. Use one of: \(t.buckets.joined(separator: ", ")).") }
        let parts = sub.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init).filter { !$0.trimmed.isEmpty }
        if parts.isEmpty { return (b, "") }
        if parts.count > maxDepth { throw bad("At most \(maxDepth) folder levels under \(b).") }
        for p in parts { let i = folderIssues(p); if !i.isEmpty { throw bad("Folder '\(p)': \(i.joined(separator: "; ")).") } }
        let s = parts.joined(separator: "/"), parent = ([b] + parts.dropLast()).joined(separator: "/"), known = t.known
        if !known.contains("\(b)/\(s)"), !known.contains(parent) { throw bad("\(b)/\(s) is more than one new folder level.") }
        return (b, s)
    }
}
