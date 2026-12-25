// Tidy naming policy: find bad names with fixed rules and clean only those.
// Casing and separator style are kept, a date is never at the start, good names are never touched, cleaning is idempotent.
import Foundation

public struct NameCheck {
    public let name: String
    public var new = "", issues: [String] = [], needsTitle = false, date = "", style = " "
    public var bad: Bool { !issues.isEmpty }
    public var reason: String { issues.map { TidyNames.issueLabels[$0] ?? $0 }.joined(separator: "; ") }
}

public struct LeadingDate { public var date: String, time: String, rest: String, sep: String, iso = true }

public enum TidyNames {
    static let maxLen = 150, targetLen = 120, maxBytes = 255
    public static let issueLabels = [
        "default": "camera / scanner / default name", "copy": "copy marker or (1) duplicate suffix",
        "leading-date": "date at the start (breaks alphabetical sorting)", "spaces": "extra whitespace",
        "separators": "repeated or mixed separators", "chars": "odd or invalid characters", "long": "very long name",
        "double-ext": "doubled extension", "junk": "website / download tag",
        "order": "version after the date (policy: Title-Version-Date)",
    ]
    static let leadingDateRule = "no date at the start (a date may be a suffix)"
    public static let separators = ["auto": "", "space": " ", "dash": "-", "underscore": "_"]

    static let ext = Rx(#"^[A-Za-z0-9]{0,7}[A-Za-z][A-Za-z0-9]{0,7}$"#)
    static let zeroWidth = Rx("[\\u200b\\u200c\\u200d\\u2060\\ufeff]")
    static let control = Rx(#"[\x00-\x1f\x7f]"#), invalid = Rx(#"[<>"|?*\\]"#)
    static let pin = Rx(#"^[_!@#~+]+(?=[^\W_])"#), dunder = Rx(#"^__\w+__$"#)
    static let cameraP = #"(?:IMG|IMAG|DSC|DSCN|DSCF|DCIM|PXL|MVIMG|VID|MOV|GOPR|GH\d{2}|SAM|WP|PANO|BURST|P\d{3,})[-_ ]?\d{3,}(?:[-_ ]?\d+)*(?:[-_ ](?:BURST\d+|COVER|MP|PORTRAIT|HDR|NIGHT))*"#
    static let scanP = #"(?:scan|scanned|scanner|scanned[ _-]document)(?:[-_ ]?\d+)*"#
    static let defaultName = Rx("^(?:" + cameraP + "|" + scanP
        + #"|(?:document|doc|untitled(?:[ _-](?:folder|document))?|new[ _-](?:folder|document|text[ _-]document|microsoft[ _-]\w+[ _-]document)|image|img|file|download|downloads|photo|picture|pic|video|audio|recording|new[ _-]recording|attachment|unnamed|unknown|noname|output|export|temp|tmp)(?:[-_ ]?\d+)*"#
        + #"|(?:screenshot|screen[ _-]shot|bildschirmfoto|capture[ _-]d.[ée]cran|screen[ _-]recording)\b.*"#
        + #"|whatsapp[ _-](?:image|video|audio)\b.*|(?:19|20)\d{6}[-_ T]?\d{4,6}(?:[-_ ]?\d+)*|\d+)$"#, Rx.i)
    static let defaultPrefix = Rx("^(?:" + cameraP + "|" + scanP + #")[-_ ]+(?=.*[^\W\d_])"#, Rx.i)
    static let copyPrefix = Rx(#"^(?:copy[ _-]of|kopie[ _-]von|copie[ _-]de)[ _-]+(?=\S)"#, Rx.i)
    static let copySuffix = Rx(#"(?:\s*[-_]?\s*\b(?:copy|kopie|copie)(?:\s*\(?\d{1,3}\)?)?|\s*\(\d{1,3}\)|\s*\[\d{1,3}\])$"#, Rx.i)
    static let webTag = Rx(#"\s*[\[(](?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:org|com|net|info|io|ru|to|me|cc|se|is|lol|li)[\])]"#, Rx.i)
    static let ldTime = #"(?:(?:[ _-]at[ _-]|[ T_-])(?P<t>[01]\d|2[0-3])[.:h-]?(?P<mi>[0-5]\d)(?:[.:-]?(?P<se>[0-5]\d))?)?"#
    static let ldTail = #"(?!\d)(?P<sep>[\s_.,;-]+)(?P<rest>.*)$"#
    static let leadDMY = Rx(#"^(?P<a>0?[1-9]|[12]\d|3[01])(?P<s>[-_. ])(?P<b>0?[1-9]|[12]\d|3[01])(?P=s)(?P<y>(?:19|20)\d{2})"# + ldTime + ldTail, [.dotMatchesLineSeparators, .caseInsensitive])
    static let leadISO = Rx(#"^(?P<y>(?:19|20)\d{2})(?P<s>[-_. ]?)(?P<m>0[1-9]|1[0-2])(?:(?P=s)(?P<d>0[1-9]|[12]\d|3[01]))?"# + ldTime + ldTail, [.dotMatchesLineSeparators, .caseInsensitive])
    static let letter = Rx(#"[^\W\d_]"#)
    static let dateThenVersion = Rx(#"^(?P<title>.*?[^\W_].*?)(?P<s1>[ _-]+)(?P<date>(?:19|20)\d{2}(?P<ds>[-_.]?)(?:0[1-9]|1[0-2])(?:(?P=ds)(?:0[1-9]|[12]\d|3[01]))?)(?P<s2>[ _-]+)(?P<ver>(?:v|ver|version|rev|r)[ ._-]?\d+(?:\.\d+){0,3}[a-z]?)$"#, Rx.i)
    static let dateAny = Rx(#"(?<!\d)((?:19|20)\d{2})[-_.]?(0[1-9]|1[0-2])(?:[-_.]?(0[1-9]|[12]\d|3[01]))?(?!\d)"#)
    static let prefixDate = Rx(#"(?<!\d)((?:19|20)\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?!\d)"#)

    static func iso(_ y: String, _ m: String, _ d: String?) -> String { "\(y)-\(m)" + (d.map { "-\($0)" } ?? "") }

    public static func leadingDate(_ stem: String) -> LeadingDate? {
        for (rx, isISO) in [(leadISO, true), (leadDMY, false)] {
            guard let m = rx.match(stem), letter.test(m["rest"]!) else { continue }
            let time = [m["t"], m["mi"], m["se"]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ".")
            if isISO { return LeadingDate(date: iso(m["y"]!, m["m"]!, m["d"]), time: time, rest: m["rest"]!, sep: m["sep"]!) }
            let a = Int(m["a"]!)!, b = Int(m["b"]!)!
            let day: Int, mon: Int
            if a > 12 || (m["s"] == "." && b <= 12) { day = a; mon = b } else if b > 12 { day = b; mon = a } else {
                // Day and month cannot be told apart: the date moves as written, it is not reinterpreted.
                let raw = (stem as NSString).substring(to: m.start("y") + 4)
                return LeadingDate(date: raw, time: time, rest: m["rest"]!, sep: m["sep"]!, iso: false)
            }
            if mon > 12 { return nil }
            return LeadingDate(date: iso(m["y"]!, String(format: "%02d", mon), String(format: "%02d", day)), time: time, rest: m["rest"]!, sep: m["sep"]!)
        }
        return nil
    }
    private static func styleFor(_ rest: String, _ sep: String) -> String {
        let s = separatorStyle(rest, "")
        if !s.isEmpty { return s }
        return sep.contains("_") ? "_" : sep.contains("-") && !sep.contains(" ") ? "-" : " "
    }
    public static func moveDateToEnd(_ name: String, isDir: Bool = false) -> String {
        let (stem, ext) = splitExt(name, isDir: isDir)
        guard let ld = leadingDate(stem) else { return name }
        let style = styleFor(ld.rest, ld.sep)
        return collapse(ld.rest, style) + style + ld.date + (ld.time.isEmpty ? "" : style + ld.time) + (ext.isEmpty ? "" : ".\(ext)")
    }
    public static func splitExt(_ name: String, isDir: Bool = false) -> (stem: String, ext: String) {
        if isDir { return (name, "") }
        let p = name.rpart(".")
        if !p.found || p.head.strip(" .").isEmpty || ext.match(p.tail) == nil { return (name, "") }
        return (p.head, p.tail)
    }
    private static let styleRx = [" ", "-", "_"].map { ($0, Rx(#"(?<=[^\W_])"# + Rx.escape($0) + #"+(?=[^\W_])"#)) }
    static func separatorStyle(_ text: String, _ fallback: String = " ") -> String {
        let counts = styleRx.map { ($0.0, $0.1.all(text).count) }
        let best = counts.map(\.1).max()!
        return best == 0 ? fallback : counts.first { $0.1 == best }!.0
    }
    static func findDate(_ text: String) -> String { dateAny.search(text).map { iso($0[1]!, $0[2]!, $0[3]) } ?? "" }
    private static let colonSpace = Rx(#"\s*:\s+"#)
    static func cleanChars(_ stem: String, _ style: String) -> String {
        var s = control.sub(zeroWidth.sub(stem, ""), " ")
        s = s.replacingOccurrences(of: "/", with: style == " " ? " - " : "-")
        s = colonSpace.sub(s, style == " " ? " - " : "-").replacingOccurrences(of: ":", with: "-")
        return invalid.sub(s, "")
    }
    private static let ws = Rx(#"\s+"#), us = Rx("_{2,}"), dd = Rx(#"(?<! )-{2,}(?! )"#), sdd = Rx(" -{2,} "), mix = Rx("(?:_-|-_)[-_]*")
    private static let sus = Rx(" ?_ "), su = Rx(#" _(?=\S)"#), multi = Rx("(?: - ){2,}| -(?: -)+ "), half = Rx(#"(?<=\S)- (?=\S)"#)
    static func collapse(_ stemIn: String, _ style: String) -> String {
        var s = stemIn, head = ""
        if let m = pin.match(s) { head = m.string; s = (s as NSString).substring(from: m.end) }
        s = us.sub(ws.sub(s, " "), "_")
        s = mix.sub(sdd.sub(dd.sub(s, "-"), " - "), "-")
        s = multi.sub(su.sub(sus.sub(s, " "), " "), " - ")
        if style != " " { s = half.sub(s, "-") }
        return head + s.strip(" -_.,;")
    }
    static func truncate(_ stem: String, _ tail: String, _ limit: Int) -> String {
        if stem.clen <= limit { return stem }
        let keeps = !tail.isEmpty && stem.hasSuffix(tail)
        let body = keeps ? stem.cprefix(stem.clen - tail.clen) : stem
        let room = max(10, limit - tail.clen)
        var cut = Array(body.unicodeScalars.prefix(room))
        if let sp = cut.lastIndex(where: { $0 == " " || $0 == "-" || $0 == "_" }), sp > room / 2 { cut = Array(cut[..<sp]) }
        let c = String(scalars: cut).rstrip(" -_.,;")
        return keeps ? c + tail : c
    }

    public static func check(_ name: String, isDir: Bool = false, moveDates: Bool = true) -> NameCheck {
        var res = NameCheck(name: name)
        if name.isEmpty || name.hasPrefix(".") { return res }
        let (stem, ext) = splitExt(name, isDir: isDir)
        if dunder.match(stem) != nil { return res }
        var issues: [String] = []
        let style = separatorStyle(stem)
        res.style = style
        var s = stem
        if !isDir, !ext.isEmpty, s.lowercased().hasSuffix("." + ext.lowercased()), !s.cprefix(s.clen - ext.clen - 1).strip(" .").isEmpty {
            s = s.cprefix(s.clen - ext.clen - 1); issues.append("double-ext")
        }
        var t = cleanChars(s, style)
        if !t.same(s) { issues.append("chars"); s = t }
        t = webTag.sub(s, "")
        if !t.same(s), !t.strip(" -_.,").isEmpty { issues.append("junk"); s = t }
        t = s
        var hit = false
        for _ in 0..<4 where copyPrefix.test(t) || copySuffix.test(t) {
            let u = copySuffix.sub(copyPrefix.sub(t, ""), "").rstrip(" -_")
            if u.same(t) || u.strip(" -_.").isEmpty { break }
            t = u; hit = true
        }
        if hit { issues.append("copy"); s = t }
        t = ws.sub(s, " ").trimmed
        if !t.same(s) { issues.append("spaces"); s = t }
        t = collapse(s, style)
        if !t.same(s) { issues.append("separators"); s = t }
        res.date = findDate(s)
        if defaultName.match(s) != nil {
            res.issues = ["default"] + issues; res.needsTitle = true
            return res
        }
        t = defaultPrefix.sub(s, "")
        if !t.same(s) {
            issues.insert("default", at: 0)
            if let pd = prefixDate.search(s.cprefix(s.clen - t.clen)), findDate(t).isEmpty {
                res.date = iso(pd[1]!, pd[2]!, pd[3])
                t = t + separatorStyle(t) + res.date
            }
            s = t
        }
        if let ld = leadingDate(s) {
            issues.append("leading-date")
            if moveDates {
                let rest = collapse(ld.rest, style), rs = styleFor(rest, ld.sep)
                if ld.iso { res.date = ld.date }
                s = rest + rs + ld.date + (ld.time.isEmpty ? "" : rs + ld.time)
            }
        }
        if moveDates, !issues.contains("leading-date"), let m = dateThenVersion.match(s) {
            issues.append("order")
            s = m["title"]! + m["s2"]! + m["ver"]! + m["s1"]! + m["date"]!
        }
        let dotExt = ext.isEmpty ? "" : ".\(ext)"
        if (s + dotExt).clen > maxLen || (s + dotExt).utf8.count > maxBytes {
            issues.append("long")
            let tail = !res.date.isEmpty && s.hasSuffix(res.date) ? s.cdrop(max(0, s.clen - res.date.clen - 1)) : ""
            s = truncate(s, tail, targetLen - (ext.isEmpty ? 0 : ext.clen + 1))
            while (s + dotExt).utf8.count > maxBytes - 10 { s = s.cprefix(s.clen - 1).rstrip(" -_.,;") }
        }
        s = s.strip(" ")
        res.issues = issues
        if !issues.isEmpty {
            if s.strip(" -_.,;").isEmpty { res.needsTitle = true; return res }
            if (s + dotExt).same(name) { res.issues = [] } else { res.new = s + dotExt }
        }
        return res
    }

    private static let leadJunkDate = Rx(#"^\W*(?:19|20)\d{2}(?:[-_.]\d{2}){1,2}\W*"#), titleChars = Rx(#"[^\w .,()&+'@#-]+"#)
    /// A model-suggested title turned into a policy name: casing kept, cleaned, date only as a suffix.
    public static func titled(_ title: String, _ chk: NameCheck, ext: String = "", separator: String = "auto", isDir: Bool = false) -> String {
        var t = title.trimmed
        let (st, e) = splitExt(t, isDir: isDir)
        if !e.isEmpty, !ext.isEmpty, e.lowercased() == ext.lowercased() { t = st }
        t = titleChars.sub(webTag.sub(cleanChars(leadJunkDate.sub(t, "").trimmed, " "), ""), " ")
        var sep = separators[separator] ?? ""
        if sep.isEmpty {
            sep = chk.style != " " && !chk.needsTitle && !separatorStyle(splitExt(chk.name, isDir: isDir).stem, "").isEmpty ? chk.style : " "
        }
        let words = t.split(whereSeparator: { $0.isWhitespace }).prefix(10)
        if words.isEmpty { return "" }
        t = collapse(words.joined(separator: sep), sep)
        if !chk.date.isEmpty, !t.contains(chk.date) { t += sep + chk.date }
        t = truncate(t, "", targetLen - (ext.isEmpty ? 0 : ext.clen + 1))
        let name = t + (ext.isEmpty ? "" : ".\(ext)")
        let again = check(name, isDir: isDir)
        return again.needsTitle ? "" : (again.new.isEmpty ? name : again.new)
    }

    /// Hard validity of a name a person typed or a plan holds.
    public static func problems(_ name: String, ext: String = "", isDir: Bool = false) -> [String] {
        if name.trimmed.isEmpty { return ["empty name"] }
        var out: [String] = []
        if name.unicodeScalars.contains(where: { "/\\:\0".unicodeScalars.contains($0) }) { out.append("no path separators (/ \\ :)") }
        if control.test(name) { out.append("no control characters") }
        if name.hasPrefix(".") || name.hasPrefix(" ") || name.hasSuffix(" ") || name.hasSuffix(".") {
            out.append("must not start with '.' or ' ' or end with ' ' or '.'")
        }
        if name.utf8.count > maxBytes { out.append("at most \(maxBytes) bytes") }
        if !ext.isEmpty, !isDir, !name.lowercased().hasSuffix("." + ext.lowercased()) { out.append("keep the extension .\(ext)") }
        if leadingDate(splitExt(name, isDir: isDir).stem) != nil { out.append(leadingDateRule) }
        return out
    }
}
