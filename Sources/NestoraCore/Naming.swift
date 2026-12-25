// Naming conventions for reorganisation proposals: presets, templates, versions, cases, dates and per-system checks.
import Foundation

public struct NamingConvention: Equatable {
    public var preset = "iso-kebab", template = "{name}-{version}-{date}", textCase = "kebab", dateFormat = "YYYY-MM-DD"
    public var versionFormat = "v01", maxWords = 6, maxLength = 80, targetOS = "portable", seqDigits = 3, seqStart = 1
    public var project = "", client = "", asciiOnly = false, lowercaseExt = true, useModelStems = true, dateSource = "content"
    public init() {}
    public init(preset id: String) throws {
        guard let p = Naming.presets.first(where: { $0.id == id }) else {
            throw NestoraError(.invalid, "Unknown naming preset '\(id)'. Choose from: \(Naming.presets.map(\.id).joined(separator: ", "))")
        }
        preset = id; template = p.template; textCase = p.textCase
        dateFormat = p.dateFormat; versionFormat = p.versionFormat; dateSource = p.dateSource
    }
    public init(json d: JSON) throws {
        self.init()
        if let id = d["preset"].str, Naming.presets.contains(where: { $0.id == id }) { try self.init(preset: id) }
        template = d["template"].str ?? template; textCase = d["case"].str ?? textCase
        dateFormat = d["date_format"].str ?? dateFormat; versionFormat = d["version_format"].str ?? versionFormat
        maxWords = d["max_words"].int ?? maxWords; maxLength = d["max_length"].int ?? maxLength
        targetOS = d["target_os"].str ?? targetOS; seqDigits = d["seq_digits"].int ?? seqDigits; seqStart = d["seq_start"].int ?? seqStart
        project = d["project"].str ?? project; client = d["client"].str ?? client
        asciiOnly = d["ascii_only"].flag ?? asciiOnly; lowercaseExt = d["lowercase_ext"].flag ?? lowercaseExt
        useModelStems = d["use_llm_stems"].flag ?? useModelStems; dateSource = d["date_source"].str ?? dateSource
        try validate()
    }
    public var json: JSON {
        ["preset": .string(preset), "template": .string(template), "case": .string(textCase), "date_format": .string(dateFormat),
         "version_format": .string(versionFormat), "max_words": .int(maxWords), "max_length": .int(maxLength), "target_os": .string(targetOS),
         "seq_digits": .int(seqDigits), "seq_start": .int(seqStart), "project": .string(project), "client": .string(client),
         "ascii_only": .bool(asciiOnly), "lowercase_ext": .bool(lowercaseExt), "use_llm_stems": .bool(useModelStems), "date_source": .string(dateSource)]
    }
    public mutating func validate() throws {
        func need(_ ok: Bool, _ m: String) throws { if !ok { throw NestoraError(.invalid, m) } }
        try need(Naming.cases.contains(textCase), "case must be one of \(Naming.cases.joined(separator: ", "))")
        try need(Naming.dateFormats.contains(dateFormat), "date format must be one of \(Naming.dateFormats.joined(separator: ", "))")
        try need(Naming.versionFormats.contains(versionFormat), "version format must be one of \(Naming.versionFormats.joined(separator: ", "))")
        try need(["content", "any"].contains(dateSource), "date source must be 'content' or 'any'")
        try need(Naming.systems.contains(targetOS), "target OS must be one of \(Naming.systems.joined(separator: ", "))")
        let bad = Rx(#"\{(\w+)\}"#).all(template).map { $0[1]! }.filter { !Naming.tokens.contains($0) }
        try need(bad.isEmpty, "unknown token(s) \(bad.map { "{\($0)}" }.joined(separator: ", ")); use \(Naming.tokens.map { "{\($0)}" }.joined(separator: ", "))")
        template = Naming.dateLast(template)
        try need(Rx(#"\{(name|orig|seq|date|jd|topic|project)\}"#).test(template), "template needs at least one of {name} {orig} {seq} {date} {jd} {topic} {project}")
        maxLength = max(8, min(maxLength, 240)); maxWords = max(1, min(maxWords, 20)); seqDigits = max(1, min(seqDigits, 8))
    }
    public var label: String { Naming.presets.first { $0.id == preset }?.name ?? "Custom" }
}

public struct NameContext {
    public var orig: String, ext = "", stem = "", date = "", project = "", client = "", topic = "", kind = "", para = "", jd = "", seq = 0
    public init(_ orig: String, ext: String = "", stem: String = "", date: String = "", project: String = "", client: String = "", topic: String = "") {
        self.orig = orig; self.ext = ext; self.stem = stem; self.date = date; self.project = project; self.client = client; self.topic = topic
    }
}

public enum Naming {
    public struct Preset: Identifiable {
        public let id: String, name: String, example: String, template: String, textCase: String
        public var dateFormat = "YYYY-MM-DD", versionFormat = "v01", dateSource = "content"
    }
    public static let tokens = ["date", "year", "month", "name", "orig", "version", "project", "client", "topic", "kind", "para", "jd", "seq", "ext"]
    public static let cases = ["kebab", "snake", "camel", "pascal", "title", "train", "lower", "keep"]
    public static let dateFormats = ["YYYY-MM-DD", "YYYYMMDD", "YYYY_MM_DD", "YYYY-MM", "YYYY"]
    public static let versionFormats = ["v01", "v001", "v1", "V01", "v1.0", "v1.0.0", "1.0", "r01", "rev1", "ver1"]
    public static let systems = ["portable", "macos", "windows", "linux"]
    public static let presets: [Preset] = [
        Preset(id: "iso-kebab", name: "Name + ISO date", example: "quarterly-report-v02-2025-03-14.pdf", template: "{name}-{version}-{date}", textCase: "kebab"),
        Preset(id: "name-version-date", name: "Name-Version-Date", example: "quarterly-report_v02_2025-03-14.pdf", template: "{name}_{version}_{date}", textCase: "kebab"),
        Preset(id: "date-name-version", name: "Records", example: "quarterly_report_v02_20250314.pdf", template: "{name}_{version}_{date}", textCase: "snake", dateFormat: "YYYYMMDD", dateSource: "any"),
        Preset(id: "snake", name: "snake_case", example: "quarterly_report_v02.pdf", template: "{name}_{version}", textCase: "snake"),
        Preset(id: "camel", name: "camelCase", example: "quarterlyReportV02.pdf", template: "{name}{version}", textCase: "camel", versionFormat: "V01"),
        Preset(id: "title", name: "Title Case", example: "Quarterly Report v02.pdf", template: "{name} {version}", textCase: "title"),
        Preset(id: "johnny", name: "Johnny.Decimal ID", example: "31.04-quarterly-report.pdf", template: "{jd}-{name}-{version}", textCase: "kebab"),
        Preset(id: "client-project", name: "Client/Project", example: "studio_kiln_kickoff-notes_v01.pdf", template: "{client}_{project}_{name}_{version}", textCase: "kebab"),
        Preset(id: "sequence", name: "Name + sequence", example: "coast-photos-001.jpg", template: "{name}-{seq}", textCase: "kebab"),
        Preset(id: "bridge", name: "Project-Seq-Date", example: "kiln_001_20250314.jpg", template: "{project}_{seq}_{date}", textCase: "kebab", dateFormat: "YYYYMMDD", dateSource: "any"),
        Preset(id: "keep", name: "Keep names", example: "only fixes what is broken", template: "{orig}", textCase: "keep"),
    ]
    static let methodPreset = ["johnny": "johnny", "chrono": "date-name-version", "project": "client-project", "flatten": "keep"]
    static let reserved = Set(["CON", "PRN", "AUX", "NUL", "COM¹", "COM²", "COM³", "LPT¹", "LPT²", "LPT³"] + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] })
    static func illegal(_ os: String) -> Set<Unicode.Scalar> {
        Set((os == "linux" ? "/" : os == "macos" ? ":/" : "<>:\"/\\|?*").unicodeScalars)
    }
    static let maxBytes = 255

    private static let leadDate = Rx(#"^((?:\{(?:date|year|month)\}[-_ .]*)+)(.+)$"#), otherToken = Rx(#"\{(?!date|year|month)\w+\}"#)
    private static let sepRx = Rx("[-_ .]"), dateToken = Rx(#"\{(?:date|year|month)\}"#)
    /// A template that starts with a date is reordered so the date comes last.
    static func dateLast(_ t: String) -> String {
        guard let m = leadDate.match(t), otherToken.test(m[2]!) else { return t }
        let sep = sepRx.search(m[1]!)?.string ?? sepRx.search(m[2]!)?.string ?? "-"
        return m[2]!.strip("-_ ./") + sep + dateToken.all(m[1]!).map(\.string).joined(separator: sep)
    }

    static let version = Rx(#"(?:^|[\s_.\-(])(?:v|ver|version|rev|r)[\s_.\-]?(\d{1,4})(?:\.(\d{1,3}))?(?:\.(\d{1,3}))?(?=$|[\s_.\-)])"#, Rx.i)
    static let copyMark = Rx(#"(?:[\s_\-]*\((\d{1,3})\)|[\s_\-]+copy(?:[\s_\-]*\d+)?|[\s_\-]+final(?:[\s_\-]+final)*)$"#, Rx.i)
    static let dates = [Rx(#"(?<!\d)(?:19|20)\d{2}[-_/.]?\d{2}[-_/.]?\d{2}(?!\d)"#), Rx(#"(?<!\d)(?:19|20)\d{2}[-_/.]\d{1,2}(?!\d)"#)]
    private static let camelBreak = Rx("([a-z])([A-Z])"), wordSplit = Rx(#"[^\w]+|_"#)

    public static func parseVersion(_ stem: String) -> (Int, Int, Int)? {
        version.all(stem).last.map { (Int($0[1]!)!, Int($0[2] ?? "0")!, Int($0[3] ?? "0")!) }
    }
    static func format(_ v: (Int, Int, Int)?, _ f: String) -> String {
        guard let (n, m, p) = v else { return "" }
        let two = String(format: "%02d", n)
        switch f {
        case "v001": return "v" + String(format: "%03d", n)
        case "v1": return "v\(n)"
        case "V01": return "V" + two
        case "v1.0": return "v\(n).\(m)"
        case "v1.0.0": return "v\(n).\(m).\(p)"
        case "1.0": return "\(n).\(m)"
        case "r01": return "r" + two
        case "rev1": return "rev\(n)"
        case "ver1": return "ver\(n)"
        default: return "v" + two
        }
    }
    public static func formatDate(_ iso: String, _ f: String) -> String {
        let p = iso.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let y = p.first, y.count == 4, y.isDigits else { return "" }
        let mo = p.count > 1 && p[1].isDigits ? p[1] : "", d = p.count > 2 && p[2].isDigits ? p[2] : ""
        if f == "YYYY" { return y }
        if f == "YYYY-MM" { return mo.isEmpty ? y : "\(y)-\(mo)" }
        return [y, mo, d].filter { !$0.isEmpty }.joined(separator: f == "YYYYMMDD" ? "" : f == "YYYY_MM_DD" ? "_" : "-")
    }
    static func words(_ text: String, _ maxWords: Int = 6, _ asciiOnly: Bool = false) -> [String] {
        var s = version.sub(copyMark.sub(text.precomposedStringWithCanonicalMapping, ""), " ")
        for rx in dates { s = rx.sub(s, " ") }
        s = Names.asciiFold(camelBreak.sub(s) { $0[1]! + " " + $0[2]! })
        if asciiOnly { s = String(scalars: s.decomposedStringWithCompatibilityMapping.unicodeScalars.filter(\.isASCII)) }
        let raw = wordSplit.split(s).filter { !$0.isEmpty }.map { $0.lowercased() }
        let kept = raw.filter { !["final", "copy", "latest"].contains($0) }
        return Array((kept.isEmpty ? raw : kept).prefix(maxWords))
    }
    static func apply(_ w: [String], _ c: String) -> String {
        guard let first = w.first else { return "" }
        switch c {
        case "snake": return w.joined(separator: "_")
        case "camel": return first + w.dropFirst().map(\.upperFirst).joined()
        case "pascal": return w.map(\.upperFirst).joined()
        case "title": return w.map(\.upperFirst).joined(separator: " ")
        case "train": return w.map(\.upperFirst).joined(separator: "-")
        case "lower": return w.joined(separator: " ")
        default: return w.joined(separator: "-")
        }
    }
    /// What is wrong with a name on the chosen system.
    public static func issues(_ name: String, _ os: String = "portable") -> [String] {
        var out: [String] = []
        let set = illegal(os)
        let bad = Set(name.unicodeScalars.filter { set.contains($0) || $0.value < 32 || $0.value == 127 }).sorted { $0.value < $1.value }
        if !bad.isEmpty { out.append("illegal characters: " + bad.map { "'\(String($0).debugDescription.dropFirst().dropLast())'" }.joined(separator: " ")) }
        if os == "windows" || os == "portable" {
            let head = name.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            if reserved.contains(head.uppercased().rstrip(" ")) { out.append("reserved Windows device name") }
            if name.hasSuffix(" ") || name.hasSuffix(".") { out.append("ends in a dot or space (Windows strips these)") }
        }
        if name.utf8.count > maxBytes { out.append("longer than \(maxBytes) bytes") }
        if ["", ".", ".."].contains(name) { out.append("empty name") }
        if os == "portable", name.hasPrefix("-") { out.append("starts with '-' (looks like a command option)") }
        return out
    }
    private static let dashes = Rx("-{2,}")
    static func sanitize(_ nameIn: String, _ os: String = "portable") -> String {
        let set = illegal(os)
        let name = String(scalars: nameIn.precomposedStringWithCanonicalMapping.unicodeScalars.map { set.contains($0) || $0.value < 32 || $0.value == 127 ? "-" : $0 })
        var (stem, ext) = Names.splitExt(name)
        if os == "windows" || os == "portable" {
            stem = stem.rstrip(" .")
            if reserved.contains((stem.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? "").uppercased()) { stem += "-file" }
        }
        if os == "portable" { stem = stem.lstrip("-") }
        stem = dashes.sub(stem, "-").trimmed
        if stem.isEmpty { stem = "file" }
        ext = ext.isEmpty ? "" : ".\(ext)"
        while (stem + ext).utf8.count > maxBytes { stem = stem.cprefix(stem.clen - 1) }
        return stem + ext
    }

    private static let parts = Rx(#"\{\w+\}|[^{]+|\{"#), alnum = Rx(#"[^\W_]"#), digits = Rx(#"\d+"#), usesDate = Rx(#"\{(date|year|month)\}"#)
    public static func render(_ c: NamingConvention, _ x: NameContext) -> String {
        let stem = Names.splitExt(x.orig).stem
        let ext = c.lowercaseExt ? x.ext.lowercased() : x.ext
        if c.preset == "keep" || c.template.trimmed == "{orig}" { return sanitize(x.orig, c.targetOS) }
        var ws = words(x.stem.isEmpty ? stem : x.stem, c.maxWords, c.asciiOnly)
        if ws.isEmpty { ws = words(stem, c.maxWords, c.asciiOnly) }
        func cased(_ t: String, _ n: Int = 4) -> String { apply(words(t, n, c.asciiOnly), c.textCase) }
        let date = x.date.isEmpty ? Names.findDate(stem) ?? "" : x.date
        var v: [String: String] = [
            "date": formatDate(date, c.dateFormat), "year": date.cprefix(4).isDigits ? date.cprefix(4) : "",
            "month": date.clen >= 7 ? date.cdrop(5).cprefix(2) : "", "name": apply(ws, c.textCase), "orig": stem,
            "version": format(parseVersion(stem), c.versionFormat), "project": cased(c.project.isEmpty ? x.project : c.project),
            "client": cased(c.client.isEmpty ? x.client : c.client), "topic": cased(x.topic), "kind": cased(x.kind, 2), "para": cased(x.para, 1),
            "jd": x.jd, "seq": x.seq > 0 ? String(repeating: "0", count: max(0, c.seqDigits - String(x.seq).count)) + String(x.seq) : "",
        ]
        var drop = Set<String>()
        if v["project"] != "" || v["client"] != "" { drop = Set(words(v["project"]!, 8) + words(v["client"]!, 8)) }
        if !date.isEmpty, usesDate.test(c.template) { drop.formUnion(digits.all(date).map(\.string) + [date.filter { ("0"..."9").contains($0) }]) }
        if v["name"] != "", !drop.isEmpty {
            let kept = ws.filter { !drop.contains($0) }
            if !kept.isEmpty { v["name"] = apply(kept, c.textCase) }
        }
        // Empty tokens disappear together with the separator in front of them.
        var out = "", pending = ""
        for p in parts.all(c.template).map(\.string) {
            guard p.count > 2, p.hasPrefix("{"), p.hasSuffix("}") else { pending += p; continue }
            let val = v[String(p.dropFirst().dropLast())] ?? ""
            if !val.isEmpty {
                if !out.isEmpty || alnum.test(pending) { out += pending }
                out += val
            } else if alnum.test(pending) { out += pending }
            pending = ""
        }
        if alnum.test(pending) { out += pending }
        var st = out.strip(" -_.")
        if st.isEmpty { st = v["name"]!.isEmpty ? "file" : v["name"]! }
        if st.clen > c.maxLength { st = st.cprefix(c.maxLength).rstrip(" -_.") }
        return sanitize(ext.isEmpty ? st : "\(st).\(ext)", c.targetOS)
    }
    public static let examples = [
        NameContext("Quarterly Report FINAL v2.docx", ext: "docx", date: "2025-03-14", project: "Studio", topic: "Finance"),
        NameContext("IMG_0042.JPG", ext: "jpg", stem: "beach sunset", date: "2024-08-02", topic: "Travel"),
        NameContext("meeting notes (1).txt", ext: "txt", date: "2025-01-09", project: "Website", client: "Studio"),
        NameContext("CON.txt", ext: "txt"),
    ]
}
