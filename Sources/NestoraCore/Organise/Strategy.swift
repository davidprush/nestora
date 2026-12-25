// Ranks the thirteen strategies for a folder, with reasons. Ranking only suggests; it never proposes or moves anything.
import Foundation

public struct Strategy: Identifiable {
    public let id: String, label: String, naming: String
    public var score: Double, ruleScore: Double, modelScore: Double?, reasons: [String]
    public var json: JSON { ["id": .string(id), "label": .string(label), "spec": .string(id), "naming": .string(naming), "score": .double(score), "rule_score": .double(ruleScore), "llm_score": modelScore.map { .double($0) } ?? .null, "reasons": .strs(reasons)] }
}

public enum Strategies {
    public static let candidates: [(id: String, label: String, naming: String)] = [
        ("para", "PARA (Projects/Areas/Resources/Archives)", "iso-kebab"), ("para>chrono", "PARA with year/month inside", "iso-kebab"),
        ("para,Projects=project,Archives=chrono", "PARA hybrid (projects by client, archives by date)", "iso-kebab"), ("hierarchy", "Life categories (Work, Personal, Finance…)", "iso-kebab"),
        ("johnny", "Johnny.Decimal numbered areas", "johnny"), ("chrono", "Chronological year/month", "date-name-version"), ("type", "By file type (media by year)", "iso-kebab"),
        ("project", "By project / client", "client-project"), ("access", "ACCESS (Atlas, Calendar, Cards…)", "iso-kebab"), ("keep", "Keep structure, standardise names", "iso-kebab"),
        ("@tfidf", "Content clusters (TF-IDF)", "iso-kebab"), ("@date", "Events by date gaps (photo-library style)", "date-name-version"), ("flatten", "Flatten (all files in the root, no subfolders)", "keep"),
    ]
    public struct Profile {
        public var files = 0, folders = 0, kinds = Counter(), para = Counter(), dates = 0.0, media = 0.0, text = 0.0, confident = 0.0, generic = 0.0, goodTops: [String] = [], topics = 0, depth = 0, samples: [String] = []
        var json: JSON {
            ["files": .int(files), "folders": .int(folders), "kinds": .object(Dictionary(uniqueKeysWithValues: kinds.mostCommon.map { ($0.0, JSON.int($0.1)) })), "para": .object(Dictionary(uniqueKeysWithValues: para.mostCommon.map { ($0.0, JSON.int($0.1)) })),
             "real_date_share": .double(dates), "media_share": .double(media), "text_share": .double(text), "confident_share": .double(confident), "generic_share": .double(generic),
             "good_top_folders": .strs(goodTops), "topics": .int(topics), "depth": .int(depth), "sample_names": .strs(samples)]
        }
    }
    private static let kindish = Set("music pictures photos videos movies projects work personal software media images deep library applications public sites".split(separator: " ").map(String.init))
    public static func profile(_ tree: Tree, _ facts: [String: Facts]) -> Profile {
        var p = Profile()
        let n = Double(max(1, tree.files.count))
        var tops = Counter(), real = 0, gen = 0, conf = 0, text = 0, topics = Set<String>()
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: " ", with: "-") }
        for f in tree.files {
            guard let fa = facts[f.id] else { continue }
            p.kinds.add(fa.kind); p.para.add(fa.para); topics.insert(fa.topic)
            if !fa.date.isEmpty, fa.date != f.mtime { real += 1 }
            if fa.confidence >= 0.6 { conf += 1 }
            if f.excerpt.clen > 60 { text += 1 }
            let parts = f.parent.split(separator: "/").map(String.init)
            if let t = parts.first { tops.add(t) }
            if parts.isEmpty || parts.contains(where: { FactRules.genericDirs.contains(plain($0)) }) { gen += 1 }
        }
        p.files = tree.files.count; p.folders = tree.dirs.count; p.depth = tree.depth; p.topics = topics.count
        p.goodTops = Array(tops.keys.filter { tops[$0] >= 3 && !FactRules.genericDirs.contains(plain($0)) && !kindish.contains(plain($0)) }.prefix(20))
        p.dates = pyRound(Double(real) / n, 2); p.confident = pyRound(Double(conf) / n, 2); p.text = pyRound(Double(text) / n, 2); p.generic = pyRound(Double(gen) / n, 2)
        p.media = pyRound(Double(p.kinds["Images"] + p.kinds["Video"] + p.kinds["Audio"]) / n, 2)
        p.samples = Array(stride(from: 0, to: tree.files.count, by: max(1, tree.files.count / 25)).prefix(25)).map { tree.files[$0].rel }
        return p
    }
    static func scores(_ p: Profile) -> [String: (Double, [String])] {
        func pc(_ x: Double) -> String { "\(Int(x * 100))%" }
        let base = 40 + 40 * p.confident + (p.para.keys.count >= 3 ? 10 : 0), tops = Double(p.goodTops.count)
        let s: [String: (Double, [String])] = [
            "para": (base, ["\(pc(p.confident)) of files have a clear purpose", "good for work+life mixes"]),
            "para>chrono": (base - 8 + 25 * p.dates, ["adds year/month inside each PARA bucket", "\(pc(p.dates)) carry real dates"]),
            "para,Projects=project,Archives=chrono": (base - 4 + 8 * min(1, tops / 4), ["projects stay together by client", "archives sort by date"]),
            "hierarchy": (45 + 25 * p.confident, ["simple, familiar top folders"]),
            "johnny": (30 + (80...5000 ~= p.files ? 25 : 5) + (6...80 ~= p.topics ? 15 : 0), ["stable numeric addresses", p.topics <= 80 ? "\(p.topics) topics fit the 10×10 scheme" : "many topics: categories overflow"]),
            "chrono": (25 + 60 * p.dates, ["\(pc(p.dates)) have dates in name/content/EXIF"]),
            "type": (30 + 55 * p.media, ["\(pc(p.media)) media files"]),
            "project": (25 + 9 * min(5, tops), ["\(p.goodTops.count) meaningful top folders: " + p.goodTops.prefix(4).joined(separator: ", ")]),
            "access": (35 + 20 * p.text, ["note-taking friendly (LYT)"]),
            "keep": (20 + 60 * (1 - p.generic), ["\(pc(1 - p.generic)) already sit in meaningful folders"]),
            "@tfidf": (30 + 30 * p.text + 20 * p.generic, ["groups by what files say, not where they are", "\(pc(p.text)) have readable text"]),
            "@date": (20 + 40 * p.media + 20 * p.dates, ["groups shoots/trips/events by time gaps"]),
            "flatten": (12 + 18 * min(1, Double(p.depth) / 5) + 22 * p.generic, ["moves every file to the folder root and removes emptied subdirectories on apply", "current depth \(p.depth)"]),
        ]
        return s.mapValues { (pyRound(min(99, $0.0), 1), $0.1) }
    }
    static let system = """
    You are an expert in personal information management (PARA, Johnny.Decimal, ACCESS, chronological, by-type, by-project, content clustering). Given a profile of a folder and rule-based scores,
    rate each strategy 0-100 for this folder and give one or two concrete reasons that refer to the profile.
    Return only JSON: {"strategies":[{"id":"","score":0,"reason":""}]} using exactly the ids given.
    """
    /// Rules always score. A local model, when given, is averaged in at half weight; if it fails the rules stand alone.
    public static func rank(_ tree: Tree, _ facts: [String: Facts], model: ModelServer? = nil, op: Operation? = nil) throws -> (list: [Strategy], notes: [String]) {
        let p = profile(tree, facts), rs = scores(p)
        var ai: [String: (Double, String)] = [:], notes: [String] = []
        if let model, !tree.files.isEmpty {
            do {
                try op?.check()
                let ask: JSON = ["profile": p.json, "strategies": .array(candidates.map { ["id": .string($0.id), "label": .string($0.label), "rule_score": .double(rs[$0.id]!.0)] })]
                for row in try JSON.extract(try model.chat(system: system, user: ask.canonical, json: true, maxTokens: 1500, temperature: 0.2))["strategies"].arr where rs[row["id"].text] != nil {
                    if let n = row["score"].num { ai[row["id"].text] = (max(0, min(100, n)), row["reason"].text.cprefix(200)) }
                }
                if ai.isEmpty { notes.append("the model gave no usable ratings; rules only") }
            } catch let e as NestoraError where e.kind == .cancelled || e.kind == .swapStop { throw e } catch { notes.append("model ranking failed, rules only: \(describe(error))") }
        }
        let list = candidates.enumerated().map { n, c -> (Int, Strategy) in
            let (r, why) = rs[c.id]!, m = ai[c.id]
            return (n, Strategy(id: c.id, label: c.label, naming: c.naming, score: m.map { pyRound(0.5 * r + 0.5 * $0.0, 1) } ?? r, ruleScore: r, modelScore: m?.0, reasons: (m.map { $0.1.isEmpty ? [] : ["model: \($0.1)"] } ?? []) + why))
        }
        return (list.sorted { $0.1.score == $1.1.score ? $0.0 < $1.0 : $0.1.score > $1.1.score }.map(\.1), notes)
    }
}
