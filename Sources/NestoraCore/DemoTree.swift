// Made-up folders for trying Nestora and for its tests. Every name and text here is invented.
import Foundation

public enum DemoTree {
    static let topics = [("Harbor Website", "Statement of work for the Harbor client website relaunch. Deadline 2026-12-02. Deliverables: CMS, launch checklist."), ("Taxes", "Filed federal tax return for tax year 2023. Closed."), ("Home", "Apartment lease renewal. Rent and landlord contact. Term through 2027."),
                         ("Health", "Annual physical checkup lab result summary from the doctor."), ("Recipes", "Sourdough recipe: 75% hydration, baking at 250C."), ("Meetings", "Board meeting minutes and agenda for the weekly standup."), ("Travel", "Trip itinerary: flight to Reykjavik, hotel booking, 2024-09-12."),
                         ("Research", "Research notes and a reading list on personal knowledge management."), ("Invoices", "Invoice #2041 for consulting services, payment due 2026-03-15."), ("Career", "Resume and cover letter for the senior engineer role.")]
    static func pdf(_ text: String) -> Data {
        let t = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)"), s = "BT /F1 12 Tf 72 720 Td (\(t)) Tj ET"
        let objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>", "<< /Length \(s.utf8.count) >>\nstream\n\(s)\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
        var out = "%PDF-1.4\n", off: [Int] = []
        for (i, o) in objs.enumerated() { off.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let x = out.utf8.count
        out += "xref\n0 6\n0000000000 65535 f \n" + off.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(x)\n%%EOF\n"
        return Data(out.utf8)
    }
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    private static func put(_ root: String, _ rel: String, _ d: Data, time: Double? = nil) throws {
        let p = root + "/" + rel
        try FS.mkdirs(p.parentRel)
        if FS.lexists(p) { throw NestoraError(.safety, "Refusing to overwrite \(rel)") }
        try d.write(to: URL(fileURLWithPath: p))
        if let t = time { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: p) }
    }
    private static func empty(_ path: String) throws -> String {
        let r = FS.resolve(path)
        if FS.lexists(r), !FS.isEmptyDir(r) { throw NestoraError(.safety, "Choose a new or empty folder for the demo.") }
        try FS.mkdirs(r)
        return r
    }
    @discardableResult
    public static func make(_ path: String, files n: Int = 120, seed: UInt32 = 7) throws -> String {
        let root = try empty(path)
        var r = Mersenne(seed: seed)
        func pick<T>(_ a: [T]) -> T { a[r.below(a.count)] }
        let dirs = ["Downloads", "Desktop", "Documents/Old Stuff", "Documents/work/Clients/Harbor", "Documents/personal", "Pictures/Iceland 2024", "Pictures/Phone Dump", "misc/new folder", "Projects/website-relaunch", "Projects/website-relaunch/assets", "Archive/2021", "Music", "Ünïcödé Folder/子フォルダ", "deep/a/b/c/d/e"]
        for d in dirs + ["empty-dir"] { try FS.mkdirs(root + "/" + d) }
        let kinds = ["txt", "md", "pdf", "csv", "html", "json", "py", "dmg", "zip", "mp3"], base = 1_736_942_400.0
        var i = 0, made = 0
        while made < n {
            i += 1
            let (topic, text) = topics[i % topics.count], ext = kinds[i % kinds.count], dir = pick(dirs), date = "\(pick(["2019", "2021", "2023", "2024", "2025", "2026"]))-" + String(format: "%02d-%02d", 1 + r.below(12), 1 + r.below(28))
            let stem = pick(["\(topic) \(i)", "\(topic.lowercased().replacingOccurrences(of: " ", with: "_"))_\(date)", "IMG_\(1000 + i)", "Scan \(i)", "Document (\(i))", "\(topic)-notes-v\(i % 3)", "untitled \(i)", "\(date) \(topic)", "\(topic)  report \(i) "]), rel = "\(dir)/\(stem).\(ext)"
            if FS.lexists(root + "/" + rel) { continue }
            let body = "\(text) Reference \(i). Dated \(date).", d = ext == "pdf" ? pdf(body) : ["dmg", "zip", "mp3"].contains(ext) ? Data((0..<64).map { _ in UInt8(r.below(256)) }) : Data(body.utf8)
            try put(root, rel, d, time: base + Double(made) * 172_800)
            made += 1
        }
        for (k, x) in ["Final FINAL v2 (copy).txt", "  leading spaces.md", "résumé – Ünïcödé.txt", "日本語のメモ.txt", "UPPER CASE NOTES.TXT", "no_extension", "multi.dots.in.name.tar.gz", "emoji 🎉 party.md"].enumerated() { try put(root, "misc/\(x)", Data("odd name file \(x)".utf8), time: base + Double(k)) }
        try put(root, "misc/Screenshot 2025-03-04 at 10.22.11.png", png, time: base)
        for d in ["Downloads", "Desktop", "Documents/personal"] { try put(root, d + "/notes.txt", Data("same name in three folders".utf8), time: base) }
        try put(root, "deep/a/b/c/d/e/deep-file.md", Data("deeply nested research notes".utf8), time: base)
        try put(root, "Code/tide-clock/package.json", Data("{\"name\": \"tide-clock\"}".utf8)); try put(root, "Code/tide-clock/src/index.js", Data("module.exports = 1\n".utf8)); try put(root, "Code/tide-clock/README.md", Data("# Tide clock\n".utf8))
        return root
    }

    // The published rules corpus, byte for byte: 200 files with known answers.
    static let folders = ["Downloads", "Inbox", "misc", "old stuff", "scans/batch-a", "work/notes", "phone-export", "shared/from-team"]
    static let typed: [(String, Int, String, Int)] = [("invoice-", 3, ".pdf", 15), ("letter-", 3, ".docx", 10), ("notes-", 3, ".txt", 10), ("report-", 3, ".md", 8), ("manual-", 3, ".rtf", 4), ("ebook-", 3, ".epub", 3), ("budget-", 3, ".xlsx", 10), ("export-", 3, ".csv", 10), ("deck-", 3, ".pptx", 7), ("keynote-", 3, ".key", 3),
        ("IMG_", 4, ".jpg", 20), ("screenshot-", 3, ".png", 7), ("photo-", 3, ".heic", 3), ("track-", 3, ".mp3", 6), ("memo-", 3, ".m4a", 4), ("clip-", 3, ".mp4", 5), ("movie-", 3, ".mov", 3), ("backup-", 3, ".zip", 6), ("installer-", 3, ".dmg", 4), ("script-", 3, ".py", 8), ("app-", 3, ".js", 4), ("build-", 3, ".sh", 4),
        ("data-", 3, ".dat", 10), ("blob-", 3, ".bin", 8), ("README-", 3, "", 6), ("cache-", 3, ".tmp", 4), ("thing-", 3, ".xyz", 4)]
    static let copies = [("invoice-003.pdf", "shared/from-team/invoice-003 copy.pdf"), ("letter-002.docx", "Inbox/letter-002 (1).docx"), ("IMG_0004.jpg", "phone-export/IMG_0004 (1).jpg"), ("IMG_0004.jpg", "misc/IMG_0004 copy.jpg"), ("budget-005.xlsx", "old stuff/budget-005 copy.xlsx"), ("track-001.mp3", "misc/track-001 (2).mp3"),
        ("backup-002.zip", "old stuff/backup-002 copy.zip"), ("backup-002.zip", "scans/batch-a/backup-002 (1).zip"), ("script-004.py", "work/notes/script-004 copy.py"), ("data-007.dat", "old stuff/data-007 copy.dat")]
    public static let expected = ["files": 200, "claimed": 169, "leftovers": 31, "dupe_groups": 8, "surplus": 10, "sensitive": 4]
    @discardableResult
    public static func makeRulesCorpus(_ path: String) throws -> String {
        let root = try empty(path)
        for f in folders { try FS.mkdirs(root + "/" + f) }
        var k = 0, placed: [String: Data] = [:]
        func add(_ dir: String, _ name: String, _ d: Data) throws { try put(root, joinPath(dir, name), d, time: 1_736_942_400 + Double(k) * 172_800); k += 1 }
        for (pre, w, suf, count) in typed { for n in 1...count {
            let name = pre + String(format: "%0\(w)d", n) + suf, d = Data(String(repeating: "synthetic rules-corpus file \(name) number \(k)\n", count: 1 + k % 5).utf8)
            placed[name] = d
            try add(folders[k % folders.count], name, d)
        } }
        for (i, n) in ["id_rsa-demo", "vault-demo.kdbx", "passport-scan-001.pdf", "w2-tax-2025.pdf"].enumerated() { try add(folders[i], n, Data("synthetic sensitive-name stand-in \(i)\n".utf8)) }
        for (s, c) in copies { try add(c.parentRel, c.baseName, placed[s]!) }
        return root
    }
    /// The sample folder offered on first open: 248 invented files with the usual kinds of mess.
    @discardableResult
    public static func makeSample(_ path: String) throws -> String {
        let root = try empty(path)
        var k = 0
        let base = 1_672_920_000.0   // Jan 2023; the files spread over the three years after it
        func add(_ rel: String, _ text: String, same: Bool = false) throws {
            k += 1
            let ext = Names.splitExt(rel.baseName).ext.lowercased(), body = same ? text : text + "\nSheet \(k)."
            var d: Data
            switch ext {
            case "pdf": d = pdf(body.replacingOccurrences(of: "\n", with: " "))
            case "jpg", "png", "tif", "mov", "zip": d = png + Data(body.utf8); if !same { d.append(Data(repeating: UInt8(k % 251), count: 900 * (k % 37 + 1))) }
            default: d = Data((body + "\n").utf8)
            }
            try put(root, rel, d, time: base + Double(k * 7919 % 1150) * 86_400)
        }
        func day(_ i: Int, _ from: Int = 2024) -> String { String(format: "%d-%02d-%02d", from + i / 12 % 2, i % 12 + 1, i * 7 % 27 + 1) }
        // Documents: 96
        let bills = ["Roof Repair", "Garden Tools", "Clay Supplies", "Window Seals", "Kiln Shelves", "Boiler Service", "Fence Posts", "Seed Order", "Paint", "Chimney Sweep", "Bicycle Service"]
        for i in 0..<34 { try add("Documents/Invoices/Invoice \(bills[i % 11]) \(day(i)).pdf", "Invoice for \(bills[i % 11].lowercased()). Amount due \(40 + i * 7).00, payment within 30 days.") }
        let people = ["Landlord", "Library", "Council", "Orchard Club", "Museum", "Choir", "Neighbours"]
        for i in 0..<21 { try add("Documents/Letters/Letter to \(people[i % 7]) \(day(i, 2023)).txt", "Dear \(people[i % 7]), thank you for your letter about the \(["lease", "loan card", "path", "apples", "tickets", "concert", "hedge"][i % 7]).") }
        try add("Documents/Letters/Rent.txt", "Rent letter. The rent for the workshop is unchanged this year.", same: true)
        for i in 0..<11 { try add("Documents/old/Notes \(["Alder", "Birch", "Cedar", "Damson", "Elder", "Fir", "Gorse", "Hazel", "Ivy", "Juniper", "Larch"][i]) 2022.txt", "Old notes on trees. Finished in 2022 and kept for reference.") }
        try add("Documents/old/Lease (1).pdf", "Lease for the workshop, signed in 2023.", same: true)
        try add("Documents/Lease.pdf", "Lease for the workshop, signed in 2023.", same: true)
        try add("Documents/Kiln Manual.pdf", "Kiln manual. Heat slowly and let the kiln cool before opening.", same: true)
        try add("Documents/scan0001.pdf", "Water Meter Reading. Quarterly household record, sheet 3 of 4. Reading taken in the morning. Previous value 1482, current value 1519. Difference 37 units. No leak found at the garden tap. Next reading planned for the end of May.")
        try add("Documents/Copy of Rent Letter.md", "Rent letter draft with one correction.")
        try add("Documents/Rent  Ledger.csv", "month,rent\nJanuary,410\nFebruary,410")
        try add("Documents/2024-03-01_tax-notes.pdf", "Tax notes. Federal tax return for tax year 2023, list of receipts.")
        for n in ["Budget 2024.csv", "Budget-2024 v2.csv", "budget_2024_final.csv"] { try add("Documents/\(n)", "item,amount\nfood,2400\nfuel,900") }
        try add("Documents/Heating plan?.txt", "Heating plan for the winter.")
        try add("Documents/meeting minutes  spring.md", "Minutes of the spring meeting and the agenda for summer.")
        for i in 0..<17 { try add("Documents/\(["Recipe Rye Bread", "Recipe Plum Jam", "Reading List", "Travel Plan Coast", "Insurance Summary", "Bus Times", "Choir Songs", "Garden Diary", "Repair Guide Bicycle", "Museum Guide", "Book Notes Rivers", "Course Handout Glaze", "House Inventory", "Phone List Club", "Bird Counts", "Map Notes", "Reference Knots"][i]).\(["md", "txt", "pdf"][i % 3])", "\(["Recipe", "Reference", "Plan"][i % 3]) kept for the household. Invented text for the sample folder.") }
        // Photos: 71
        let views = ["Pier", "Cliffs", "Harbour", "Lighthouse", "Dunes", "Rock Pool", "Ferry", "Gulls"]
        for i in 0..<40 { try add("Photos/Coast Trip/\(views[i % 8]) \(i / 8 + 1).jpg", "coast \(i)") }
        try add("Photos/Coast Trip/pier.tif", String(repeating: "pier ", count: 9000), same: true)
        for i in 0..<16 { try add("Photos/Scans/Album Page \(String(format: "%02d", i + 1)).png", "album \(i)") }
        try add("Photos/Scans/map.png", String(repeating: "map ", count: 4000), same: true)
        try add("Photos/Scans/map copy.png", String(repeating: "map ", count: 4000), same: true)
        try add("Photos/2025-06-14 Harbour Wall.jpg", "harbour wall"); try add("Photos/IMG_0417.jpg", "camera"); try add("Photos/Chimney.jpg", "chimney"); try add("Photos/Chimney 2.jpg", "chimney two")
        for i in 0..<8 { try add("Photos/\(["Apple Tree", "Blue Door", "Brick Arch", "Clay Pots", "Market Day", "Old Gate", "Red Barn", "Stone Bridge"][i]).jpg", "photo \(i)") }
        // Projects: 44
        for i in 0..<17 { try add("Projects/Garden Plan/\(["Beds", "Paths", "Hedge", "Pond", "Compost", "Shed", "Greenhouse", "Orchard", "Herbs", "Roses", "Water Butt", "Tools", "Bulbs", "Fruit Cage", "Lawn", "Wall", "Bench"][i]) Plan.md", "Project Garden Plan. Task list and deadline for the \(["beds", "paths", "hedge"][i % 3]).") }
        try add("Projects/Garden Plan/Seed List.csv", "seed,packs\nbeans,2\npeas,3", same: true)
        try add("Projects/Garden Plan/Rose bed plans.md", "Project Garden Plan. Rose beds, second version.")
        for i in 0..<23 { try add("Projects/Kiln Build/\(["Base", "Bricks", "Burner", "Chimney", "Door", "Frame", "Floor", "Lid"][i % 8]) \(["Drawing", "Order", "Checklist"][i / 8]).\(["md", "txt", "pdf"][i % 3])", "Project Kiln Build. Milestone \(i % 5 + 1), draft for the build.") }
        try add("Projects/Kiln Build/parts__list.csv", "part,count\nbrick,220\nshelf,6"); try add("Projects/Kiln Build/glaze.txt", "Glaze test: two parts ash, one part clay.", same: true)
        // Downloads: 28
        try add("Downloads/pier.tif", String(repeating: "pier ", count: 9000), same: true)
        try add("Downloads/Kiln Manual (1).pdf", "Kiln manual. Heat slowly and let the kiln cool before opening.", same: true); try add("Downloads/Kiln Manual (2).pdf", "Kiln manual. Heat slowly and let the kiln cool before opening.", same: true)
        try add("Downloads/Rent.txt", "Rent letter. The rent for the workshop is unchanged this year.", same: true); try add("Downloads/Seed List (1).csv", "seed,packs\nbeans,2\npeas,3", same: true); try add("Downloads/glaze.txt", "Glaze test: two parts ash, one part clay.", same: true)
        try add("Downloads/report.pdf.pdf", "Report on the reading room. Summary and next steps."); try add("Downloads/walkthrough.mov", "walkthrough"); try add("Downloads/font pack.zip", "fonts")
        // Published test numbers, not real accounts.
        try add("Downloads/bank form.txt", "Bank form (invented). Account holder: A. Sample. Routing number: 011000015. Account number: 000123456789. IBAN: GB82 WEST 1234 5698 7654 32")
        try add("Downloads/card details.txt", "Card details (test number). Visa 4111 1111 1111 1111, expires 01/30, CVV 123."); try add("Downloads/passport scan notes.txt", "Passport number: X12345678. Social Security Number: 219-09-9999. Invented for the sample.")
        for i in 0..<16 { try add("Downloads/\(["Atlas", "Bus Map", "Catalogue", "Crossword", "Form Blank", "Leaflet", "Menu", "Newsletter", "Parking", "Poster", "Price List", "Programme", "Puzzle", "Rota", "Ticket", "Timetable"][i]) \(day(i)).\(["pdf", "txt", "html"][i % 3])", "Downloaded \(["leaflet", "guide", "form"][i % 3]) for reference.") }
        // Loose files: 9
        try add("2024-03-01 Kickoff.md", "Kickoff notes for the kiln build."); try add("loose note.txt", "Buy twine and labels.")
        for n in ["Ideas.md", "Todo Autumn.md", "Wish List.txt", "Club Rota 2025.csv", "Reminder.txt"] { try add(n, "Short household note.") }
        for n in ["empty note.txt", "placeholder.md"] { k += 1; try put(root, n, Data(), time: base + 86_400 * 700) }
        return root
    }
}
