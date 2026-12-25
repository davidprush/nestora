// Rule-based facts about each file (category, topic, project, kind, date, name). A local model may refine them.
import Foundation

public struct Facts {
    public var id: String, rel: String, name: String, ext: String, newName: String, para: String, hierarchy: String, topic: String, project: String
    public var kind: String, date: String, reason: String, confidence: Double, engine = "rules", stem = "", tags: [String] = []
    var year: String { date.cprefix(4) }
    var month: String { date.clen >= 7 ? date.cprefix(7) : "" }
}

public enum FactRules {
    /// A guess from the name and place alone, for a file that has only just appeared.
    public static func guess(rel: String) -> Facts { let n = rel.baseName; return guess(FileNode(id: "", rel: rel, name: n, ext: Names.splitExt(n).ext.lowercased(), size: 0, mtime: stamp("yyyy-MM-dd"), mtimeNs: 0)) }
    public static let para = ["Projects", "Areas", "Resources", "Archives"]
    static let hierarchy = ["Work", "Personal", "Finance", "Media", "Reference", "Software", "Archive"]
    public static let kinds: [(String, Set<String>)] = [
        ("Documents", "pdf doc docx odt rtf txt md pages tex org epub"), ("Spreadsheets", "xls xlsx xlsm csv tsv ods numbers"),
        ("Presentations", "ppt pptx key odp"), ("Images", "jpg jpeg png gif webp heic tif tiff bmp svg raw cr2 nef"),
        ("Video", "mp4 mov mkv avi webm m4v"), ("Audio", "mp3 wav flac m4a aac ogg"), ("Archives", "zip tar gz tgz bz2 xz 7z rar"),
        ("Code", "py js ts tsx jsx rs go c h cpp java rb php sh zsh html css json yml yaml toml sql swift kt ipynb"),
        ("Installers", "dmg pkg exe msi deb rpm appimage iso"),
    ].map { ($0.0, Set($0.1.split(separator: " ").map(String.init))) }
    public static func kind(_ ext: String) -> String { let e = ext.lowercased(); return kinds.first { $0.1.contains(e) }?.0 ?? "Other" }

    struct Rule { let rx: Rx, para: String, hier: String, topic: String, reason: String, conf: Double }
    static let rules: [Rule] = [
        ("tax-return|tax return|filed federal|1040|w-2|w2", "Archives", "Finance", "Taxes", "Filed tax paperwork is a closed record.", 0.8),
        ("estimated-tax|estimated tax|quarterly tax", "Projects", "Finance", "Estimated Taxes", "Estimated taxes have a due date, so they are active work.", 0.78),
        ("invoice|receipt|bank statement|statement|budget|expense|payroll|bill", "Areas", "Finance", "Money", "Money paperwork is an ongoing responsibility.", 0.72),
        ("lease|mortgage|rent|landlord|utility", "Areas", "Finance", "Home", "Housing paperwork is ongoing home administration.", 0.76),
        ("contract|sow|statement of work|proposal|client|kickoff|deliverable|deadline|launch|roadmap|sprint|milestone", "Projects", "Work", "Client Work", "Mentions deliverables or deadlines: active project work.", 0.7),
        ("meeting|minutes|agenda|standup|1on1|one-on-one|board", "Areas", "Work", "Meetings", "Meeting records belong to an ongoing role.", 0.72),
        ("resume|cv|cover letter|offer letter|performance review", "Areas", "Personal", "Career", "Career documents are maintained over time.", 0.78),
        ("health|medical|doctor|prescription|lab result|checkup|physical|insurance", "Areas", "Personal", "Health", "Health records are an ongoing responsibility.", 0.78),
        ("recipe|sourdough|cooking|baking", "Resources", "Reference", "Cooking", "Recipes are reference you consult again.", 0.78),
        ("trip|itinerary|flight|hotel|booking|travel|vacation", "Archives", "Personal", "Travel", "Travel plans are usually finished once the trip is over.", 0.62),
        ("notes|how-to|howto|guide|tutorial|cheatsheet|reference|manual|reading list|article|paper|research", "Resources", "Reference", "Notes", "Reference material to consult later.", 0.66),
        ("archive|old|backup|deprecated|obsolete|final-final|2019|2020|2021", "Archives", "Archive", "Old", "Looks inactive or historical.", 0.55),
    ].map { r in
        let keys = r.0.split(separator: "|").map { Rx.escape(String($0)) }.joined(separator: "|")
        return Rule(rx: Rx("(?<![a-z0-9])(?:" + keys + ")(?![a-z0-9])"), para: r.1, hier: r.2, topic: r.3, reason: r.4, conf: r.5)
    }
    static let genericDirs = Set("misc stuff new-folder new untitled downloads desktop documents archive archives old old-stuff temp tmp inbox files folder phone-dump".split(separator: " ").map(String.init))
    private static func spaced(_ s: String) -> String { s.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmed.pyTitle }
    private static func pathTopic(_ rel: String) -> String {
        for p in rel.split(separator: "/").dropLast().reversed().map(String.init) {
            let s = Names.slugify(p)
            if s.clen >= 3, !genericDirs.contains(s) { return spaced(p).cprefix(40) }
        }
        return ""
    }
    public static func guess(_ f: FileNode) -> Facts {
        let hay = "\(f.name) \(f.rel) \(f.excerpt.cprefix(1500))".lowercased().replacingOccurrences(of: "_", with: " ")
        let kind = kind(f.ext)
        var date = [f.meta["date"].str, Names.findDate(f.name), Names.findDate(f.rel), Names.findDate(f.excerpt.cprefix(600))].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        var r = ("Resources", "Reference", "", "No duty or deadline found: reference.", 0.4)
        if let m = rules.first(where: { $0.rx.test(hay) }) { r = (m.para, m.hier, m.topic, m.reason, m.conf) } else {
            switch kind {
            case "Images", "Video", "Audio": r = ("Resources", "Media", kind, "Media with no project goes with other media.", 0.58)
            case "Installers": r = ("Archives", "Software", "Installers", "Installers are run once, then stored.", 0.74)
            case "Code": r = ("Resources", "Software", "Code", "Source and config files.", 0.5)
            case "Archives": r = ("Archives", "Archive", "Bundles", "Compressed bundles are usually stored.", 0.5)
            default: break
            }
        }
        var topic = r.2
        if topic.isEmpty || topic == "Notes" || topic == "Old" {
            let p = pathTopic(f.rel)
            topic = !p.isEmpty ? p : topic.isEmpty ? kind : topic
        }
        let first = f.rel.contains("/") ? String(f.rel.split(separator: "/")[0]) : ""
        let project = first.isEmpty ? topic : spaced(first)
        if date.isEmpty { date = f.mtime }
        let text = f.meta["title"].text + " " + (kind != "Images" ? f.excerpt : "")
        let new = Names.ruleName(f.name, f.ext, topic, date != f.mtime || kind == "Images" ? date : nil, text.cprefix(400))
        return Facts(id: f.id, rel: f.rel, name: f.name, ext: f.ext, newName: new, para: r.0, hierarchy: r.1, topic: topic.isEmpty ? "General" : topic,
                     project: project.isEmpty ? "General" : project, kind: kind, date: date, reason: r.3, confidence: r.4)
    }
    public static func analyse(_ t: Tree) -> [String: Facts] { Dictionary(uniqueKeysWithValues: t.files.map { ($0.id, guess($0)) }) }
}
