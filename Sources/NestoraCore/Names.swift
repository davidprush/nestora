// Name standardisation used by reorganisation proposals: kebab-case words, an optional date suffix, the real extension.
import Foundation

public enum Names {
    static let photo = Rx(#"^(img|dsc|dscn|pxl|screenshot|photo|vid|mvimg)[-_ ]?\d+"#, Rx.i)
    static let maxStem = 80

    /// Strip accents from Latin letters but keep other scripts as they are.
    static func asciiFold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for ch in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if ch.isASCII { out.append(ch); continue }
            let base = String(ch).decomposedStringWithCompatibilityMapping.unicodeScalars.filter { $0.properties.canonicalCombiningClass == .notReordered }
            if base.allSatisfy(\.isASCII) { out.append(contentsOf: base) } else { out.append(ch) }
        }
        return String(out)
    }
    private static let nonWord = Rx(#"[^\w]+|_"#), dashes = Rx("-{2,}")
    static func slugify(_ s: String, maxWords: Int = 6, keepDigits: Bool = false) -> String {
        var t = asciiFold(s).lowercased().replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: ".", with: "-")
        t = dashes.sub(nonWord.sub(t, "-"), "-").strip("-")
        return t.split(separator: "-").map(String.init).filter { keepDigits || !$0.isDigits }.prefix(maxWords).joined(separator: "-")
    }
    private static let d1 = Rx(#"(?<!\d)((?:19|20)\d{2})[-_/.]?(\d{2})[-_/.]?(\d{2})(?!\d)"#)
    private static let d2 = Rx(#"(?<!\d)((?:19|20)\d{2})[-_/.](\d{1,2})(?!\d)"#)
    private static let d3 = Rx(#"(?<!\d)(20\d{2})(?!\d)"#)
    /// YYYY-MM-DD, YYYY-MM or YYYY found in the text.
    public static func findDate(_ text: String) -> String? {
        if let m = d1.search(text), let y = Int(m[1]!), let mo = Int(m[2]!), let d = Int(m[3]!), (1...12).contains(mo), (1...31).contains(d) {
            return String(format: "%04d-%02d-%02d", y, mo, d)
        }
        if let m = d2.search(text), let y = Int(m[1]!), let mo = Int(m[2]!), (1...12).contains(mo) { return String(format: "%04d-%02d", y, mo) }
        return d3.search(text)?[1]
    }
    public static func splitExt(_ name: String) -> (stem: String, ext: String) {
        if name.hasPrefix(".") && name.filter({ $0 == "." }).count == 1 { return (name, "") }
        let p = name.rpart(".")
        if !p.found || p.head.isEmpty || p.tail.contains(" ") || p.tail.clen > 8 { return (name, "") }
        return (p.head, p.tail)
    }
    public static func standardize(_ proposal: String, _ extIn: String, _ fallback: String) -> String {
        var raw = proposal.trimmed.replacingOccurrences(of: "\\", with: "/").rpart("/").tail
        raw = String(scalars: raw.unicodeScalars.filter { $0 != "\0" && $0 != "\n" && $0 != "\r" })
        if ["", ".", ".."].contains(raw) { raw = fallback }
        var (stem, proposed) = splitExt(raw)
        var ext = extIn
        if stem.lowercased().hasSuffix(".tar"), ["gz", "bz2", "xz", "zst"].contains((ext.isEmpty ? proposed : ext).lowercased()) {
            stem = String(stem.dropLast(4)); ext = "tar." + (ext.isEmpty ? proposed : ext)
        }
        proposed = ""
        ext = ext.lowercased().lstrip(".")
        let date = findDate(stem)
        var slug = slugify(stem, maxWords: 8, keepDigits: true)
        if let date {
            for cand in [slugify(date, keepDigits: true), date.replacingOccurrences(of: "-", with: "")] {
                slug = Rx("(^|-)" + Rx.escape(cand) + "(?=-|$)").sub(slug, "")
            }
            slug = dashes.sub(slug, "-").strip("-")
        }
        slug = slug.split(separator: "-", omittingEmptySubsequences: false).prefix(6).joined(separator: "-")
        if slug.isEmpty {
            slug = slugify(splitExt(fallback).stem)
            if slug.isEmpty { slug = date == nil ? "file" : "" }
        }
        var out = date != nil && !slug.isEmpty ? "\(slug)-\(date!)" : (date ?? (slug.isEmpty ? "file" : slug))
        out = out.cprefix(maxStem).strip("-")
        if out.isEmpty { out = "file" }
        return ext.isEmpty ? out : "\(out).\(ext)"
    }
    private static let folderCode = Rx(#"^(\d{2}(?:-\d{2})?|\d{2}\.\d{2}|\d{4}(?:-\d{2})?)\s*[-_ ]?\s*(.*)$"#)
    public static func standardizeFolder(_ name: String) -> String {
        let raw = asciiFold(name).trimmed
        if let m = folderCode.match(raw) {
            let rest = slugify(m[2]!, keepDigits: true)
            return rest.isEmpty ? m[1]! : "\(m[1]!)-\(rest)"
        }
        let s = slugify(raw, keepDigits: true)
        return s.isEmpty ? "folder" : s
    }
    static func isCamera(_ stem: String) -> Bool { photo.match(stem) != nil }
    static let generic = Rx(#"^(document|doc|scan|scanned|untitled|img|image|file|new|copy|download|screenshot|screen-shot|photo|dsc|dscn|pxl|vid|mvimg|notes?|unnamed|export|output|final)(-(document|copy|final|v?\d+|at|of|\d+))*$"#)
    static let stop = Set("a an and the of for to in on at by with from is are was be this that it as or our your ref reference dated page file document item amount date".split(separator: " ").map(String.init))
    static func isGeneric(_ stem: String) -> Bool { generic.match(slugify(stem, keepDigits: true)) != nil || isCamera(stem) }
    static func contentWords(_ text: String, _ n: Int = 5) -> String {
        var seen: [String] = []
        for w in slugify(text, maxWords: 40).split(separator: "-").map(String.init) where !stop.contains(w) && w.clen > 1 {
            if !seen.contains(w) { seen.append(w) }
            if seen.count == n { break }
        }
        return seen.joined(separator: "-")
    }
    static func ruleName(_ name: String, _ ext: String, _ topic: String, _ date: String?, _ text: String = "") -> String {
        let stem = splitExt(name).stem
        let use = findDate(stem) ?? date
        guard isGeneric(stem) else { return standardize(name, ext, name) }
        let cam = isCamera(stem)
        let words = text.isEmpty ? "" : contentWords(text)
        let t = !topic.isEmpty && !["general", "misc", "other"].contains(topic.lowercased()) ? slugify(topic) : ""
        var base = [words, t, cam ? "photo" : "file"].first { !$0.isEmpty }!
        if cam { base = stem.lowercased().hasPrefix("screen") ? "screenshot" : (t.isEmpty ? "photo" : t) }
        let tail = cam ? String(stem.filter { ("0"..."9").contains($0) }.suffix(4)) : ""
        let parts = [use ?? "", base, tail].filter { !$0.isEmpty }
        return standardize(parts.joined(separator: "-") + (ext.isEmpty ? "" : ".\(ext)"), ext, name)
    }
    /// name, or name-2, name-3 … so that its lower-case form is not taken.
    public static func dedupe(_ name: String, _ taken: Set<String>) -> String {
        if !taken.contains(name.lowercased()) { return name }
        let (stem, ext) = splitExt(name)
        var i = 2
        while true {
            let c = ext.isEmpty ? "\(stem)-\(i)" : "\(stem)-\(i).\(ext)"
            if !taken.contains(c.lowercased()) { return c }
            i += 1
        }
    }
    public static func safeRelative(_ path: String) -> String? {
        if path.isEmpty || path.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\n" || $0 == "\r" }) || path.hasPrefix("/") { return nil }
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { $0 != "." }
        return parts.isEmpty || parts.contains("..") ? nil : parts.joined(separator: "/")
    }
}
