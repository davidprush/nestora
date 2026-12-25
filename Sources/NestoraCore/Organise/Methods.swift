// The nine ways to arrange folders. Each one turns facts about files into folder names.
import Foundation

public struct Method: Identifiable {
    public let id: String, name: String, summary: String
    let assign: ([Facts]) -> [String: [String]]
}

public enum Methods {
    private static func each(_ f: @escaping (Facts) -> [String]) -> ([Facts]) -> [String: [String]] { { fs in Dictionary(uniqueKeysWithValues: fs.map { ($0.id, f($0)) }) } }
    static func topic(_ f: Facts) -> String { Names.standardizeFolder(f.topic.isEmpty ? "general" : f.topic) }
    private static func hier(_ f: Facts) -> String { FactRules.hierarchy.contains(f.hierarchy) ? f.hierarchy : "Reference" }
    static func isYear(_ f: Facts) -> Bool { f.year.isDigits }
    static let months = ["01-jan", "02-feb", "03-mar", "04-apr", "05-may", "06-jun", "07-jul", "08-aug", "09-sep", "10-oct", "11-nov", "12-dec"]
    private static let areas = ["Work": 10, "Personal": 20, "Finance": 30, "Media": 40, "Reference": 50, "Software": 60, "Archive": 90]
    private static func johnny(_ fs: [Facts]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for (area, items) in Dictionary(grouping: fs, by: hier) {
            let base = areas[area] ?? 50, top = String(format: "%02d-%02d ", base, base + 9) + area
            var cat: [String: String] = [:]
            for (i, t) in pySorted(Set(items.map(topic))).enumerated() { cat[t] = String(format: "%02d ", i < 8 ? base + 1 + i : base + 9) + (i < 8 ? t : "other") }
            for f in items { out[f.id] = [top, cat[topic(f)]!] }
        }
        return out
    }
    private static func access(_ f: Facts) -> [String] {
        let b: String
        if ["Images", "Video", "Audio", "Installers", "Archives"].contains(f.kind) { b = "Extras" }
        else if f.topic.lowercased() == "meetings" || (f.para == "Archives" && isYear(f)) { b = "Calendar" }
        else if f.para == "Projects" || f.para == "Areas" { b = "Spaces" }
        else if ["md", "txt", "org"].contains(f.ext) { b = "Cards" }
        else if ["Documents", "Presentations", "Spreadsheets"].contains(f.kind) { b = "Sources" }
        else { b = "Atlas" }
        return [b, b == "Calendar" && isYear(f) ? f.year : topic(f)]
    }
    public static let all: [Method] = [
        Method(id: "para", name: "PARA", summary: "Projects, Areas, Resources, Archives: by how active something is.", assign: each { [FactRules.para.contains($0.para) ? $0.para : "Resources", topic($0)] }),
        Method(id: "hierarchy", name: "Hierarchy", summary: "Life categories: Work, Personal, Finance, Media, Reference, Software, Archive.", assign: each { [hier($0), topic($0)] }),
        Method(id: "johnny", name: "Johnny.Decimal", summary: "Numbered areas (10-19) and categories (11, 12) for stable addresses.", assign: johnny),
        Method(id: "chrono", name: "Chronological", summary: "Year and month folders from content, photo data or the modified date.", assign: each { f in
            [isYear(f) ? f.year : "undated"] + (f.month.isEmpty ? [] : [months[(Int(f.month.cdrop(5).cprefix(2)) ?? 1) - 1]]) }),
        Method(id: "type", name: "By type", summary: "Documents, Spreadsheets, Images, Video, Audio, Code, Installers; media by year.", assign: each { [$0.kind] + (($0.kind == "Images" || $0.kind == "Video") && isYear($0) ? [$0.year] : []) }),
        Method(id: "project", name: "By project/client", summary: "One folder per project or client, topic inside.", assign: each { f in
            let p = Names.standardizeFolder(f.project.isEmpty ? "general" : f.project); return [p] + (topic(f) == p ? [] : [topic(f)]) }),
        Method(id: "access", name: "ACCESS", summary: "Atlas, Calendar, Cards, Extras, Sources, Spaces.", assign: each(access)),
        Method(id: "keep", name: "Keep + rename", summary: "Keep the current structure; standardise every file and folder name.", assign: each { $0.rel.split(separator: "/").dropLast().map { Names.standardizeFolder(String($0)) } }),
        Method(id: "flatten", name: "Flatten", summary: "Move every file to the folder root and drop emptied subfolders.", assign: each { _ in [] }),
    ]
    public static func get(_ id: String) throws -> Method {
        guard let m = all.first(where: { $0.id == id }) else { throw NestoraError(.invalid, "Unknown method '\(id)'. Choose from: \(all.map(\.id).joined(separator: ", "))") }
        return m
    }
}
