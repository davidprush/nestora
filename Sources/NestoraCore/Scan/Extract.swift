// Text and metadata from files. Everything is read on this Mac; nothing is sent anywhere.
import Foundation
#if canImport(PDFKit)
import PDFKit
import ImageIO
import Vision
#endif

public enum Extract {
    static let readCap = 8000, maxBytes = 25_000_000
    static let textExt = Set("md txt csv tsv json ts tsx js jsx py rs go sh zsh css html htm log yml yaml toml rtf org tex xml ini cfg c h cpp java rb php sql swift kt".split(separator: " ").map(String.init))
    static let imageExt: Set = ["jpg", "jpeg", "png", "gif", "webp", "heic", "tif", "tiff", "bmp"]

    static func compact(_ s: String) -> String { s.compacted.cprefix(readCap) }
    static func plain(_ path: String) -> String {
        guard let d = FS.read(path, limit: readCap * 2), !d.prefix(1024).contains(0) else { return "" }
        return compact(String(decoding: d, as: UTF8.self))
    }
    public static func extract(_ path: String, ext extIn: String, size: Int, ocr: Bool = false) -> (text: String, meta: JSON) {
        let ext = extIn.lowercased()
        if size <= 0 || size > maxBytes { return ("", [:]) }
        if textExt.contains(ext) { return (plain(path), [:]) }
        switch ext {
        case "pdf": return pdf(path, ocr)
        case "docx": return docx(path)
        case "xlsx", "xlsm": return xlsx(path)
        case "pptx": return pptx(path)
        default: break
        }
        if imageExt.contains(ext) { return image(path, ocr) }
        return size < 200_000 ? (plain(path), [:]) : ("", [:])
    }

    // MARK: Office
    private static func core(_ z: ZipFile) -> [String: String] {
        var out: [String: String] = [:], cur = ""
        XMLScan.parse(z.text("docProps/core.xml") ?? "") { e in
            switch e {
            case .start(let n, _, let c): cur = c ? "" : XMLScan.local(n)
            case .text(let t): if !cur.isEmpty { out[cur, default: ""] += t }
            case .end: cur = ""
            }
            return true
        }
        return out
    }
    static func docx(_ path: String) -> (String, JSON) {
        guard let z = ZipFile(path), let xml = z.text("word/document.xml") else { return ("", ["error": "unreadable"]) }
        let c = core(z)
        var meta: JSON = [:]
        if let t = c["title"], !t.isEmpty { meta["title"] = .string(t) }
        if let t = c["creator"], !t.isEmpty { meta["author"] = .string(t) }
        if let t = c["created"], t.count >= 10 { meta["created"] = .string(t.cprefix(10)) }
        var stack: [String] = [], paras: [String] = [], cur = "", direct = false
        XMLScan.parse(xml) { e in
            switch e {
            case .start(let n, _, let closed):
                if n == "w:p" && !closed && stack.last == "w:body" { direct = true; cur = "" }
                if direct, n == "w:tab" || n == "w:br" || n == "w:cr", stack.last == "w:r" { cur += n == "w:tab" ? "\t" : "\n" }
                if n == "w:p" && closed && stack.last == "w:body" { paras.append("") }
                if !closed { stack.append(n) }
            case .text(let t):
                if direct, stack.last == "w:t", stack.dropLast().last == "w:r" { cur += t }
            case .end(let n):
                if n == "w:p", stack.dropLast().last == "w:body" { paras.append(cur); direct = false }
                if stack.last == n { stack.removeLast() }
            }
            return paras.count < 400
        }
        return (compact(paras.joined(separator: " ")), meta)
    }
    private static func rels(_ z: ZipFile, _ part: String) -> [String: String] {
        let dir = part.parentRel
        var out: [String: String] = [:]
        XMLScan.parse(z.text("\(dir)/_rels/\(part.baseName).rels") ?? "") { e in
            if case .start("Relationship", let a, _) = e, let id = a["Id"], let t = a["Target"] {
                var parts = t.hasPrefix("/") ? [] : dir.split(separator: "/").map(String.init)
                for p in t.split(separator: "/") { if p == ".." { _ = parts.popLast() } else { parts.append(String(p)) } }
                out[id] = parts.joined(separator: "/")
            }
            return true
        }
        return out
    }
    static func xlsx(_ path: String) -> (String, JSON) {
        guard let z = ZipFile(path), let wb = z.text("xl/workbook.xml") else { return ("", ["error": "unreadable"]) }
        let rel = rels(z, "xl/workbook.xml")
        var sheets: [(String, String)] = []
        XMLScan.parse(wb) { e in
            if case .start(let n, let a, _) = e, XMLScan.local(n) == "sheet" { sheets.append((a["name"] ?? "", rel[a["r:id"] ?? ""] ?? "")) }
            return true
        }
        var shared: [String] = [], cur = "", inT = false, inPh = false
        XMLScan.parse(z.text("xl/sharedStrings.xml") ?? "") { e in
            switch e {
            case .start(let n, _, let c):
                let l = XMLScan.local(n)
                if l == "si" { cur = "" } else if l == "t" { inT = !c } else if l == "rPh" { inPh = !c }
            case .text(let t): if inT && !inPh { cur += t }
            case .end(let n):
                let l = XMLScan.local(n)
                if l == "si" { shared.append(cur) } else if l == "t" { inT = false } else if l == "rPh" { inPh = false }
            }
            return true
        }
        // Which cell styles are dates.
        var custom: [Int: Bool] = [:], xfs: [Bool] = [], inXfs = false
        XMLScan.parse(z.text("xl/styles.xml") ?? "") { e in
            switch e {
            case .start(let n, let a, _):
                let l = XMLScan.local(n)
                if l == "numFmt", let id = Int(a["numFmtId"] ?? "") { custom[id] = Rx("[ymdhs]", Rx.i).test(Rx(#"\[[^\]]*\]|"[^"]*"|\\."#).sub(a["formatCode"] ?? "", "")) }
                if l == "cellXfs" { inXfs = true }
                if l == "xf", inXfs { let id = Int(a["numFmtId"] ?? "") ?? 0; xfs.append(custom[id] ?? ((14...22).contains(id) || (45...47).contains(id))) }
            case .end(let n): if XMLScan.local(n) == "cellXfs" { inXfs = false }
            default: break
            }
            return true
        }
        func number(_ v: String, _ style: Int) -> String {
            guard let d = Double(v) else { return v }
            if style < xfs.count, xfs[style] {
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                return f.string(from: Date(timeIntervalSince1970: ((d - 25569) * 86400).rounded()))
            }
            return Int(v).map(String.init) ?? "\(d)"
        }
        var parts: [String] = []
        for (name, file) in sheets.prefix(3) {
            parts.append("[\(name)]")
            var rows = 0, row: [String] = [], type = "", style = 0, val = "", grab = false, has = false
            XMLScan.parse(z.text(file) ?? "") { e in
                switch e {
                case .start(let n, let a, let closed):
                    let l = XMLScan.local(n)
                    if l == "row" { row = [] } else if l == "c" { type = a["t"] ?? "n"; style = Int(a["s"] ?? "") ?? 0; val = ""; has = false } else if l == "v" || l == "t" { grab = !closed; has = true }
                case .text(let t): if grab { val += t }
                case .end(let n):
                    let l = XMLScan.local(n)
                    if l == "v" || l == "t" { grab = false } else if l == "c", has {
                        switch type {
                        case "s": row.append(Int(val).flatMap { $0 < shared.count ? shared[$0] : nil } ?? "")
                        case "b": row.append(val == "1" ? "True" : "False")
                        case "str", "inlineStr", "e": row.append(val)
                        default: row.append(number(val, style))
                        }
                    } else if l == "row" { parts.append(row.joined(separator: " ")); rows += 1 }
                }
                return rows < 40
            }
        }
        return (compact(parts.joined(separator: " ")), ["sheets": .strs(sheets.map(\.0))])
    }
    static func pptx(_ path: String) -> (String, JSON) {
        guard let z = ZipFile(path), let pres = z.text("ppt/presentation.xml") else { return ("", ["error": "unreadable"]) }
        let rel = rels(z, "ppt/presentation.xml")
        var slides: [String] = []
        XMLScan.parse(pres) { e in if case .start("p:sldId", let a, _) = e, let t = rel[a["r:id"] ?? ""] { slides.append(t) }; return true }
        var parts: [String] = []
        for s in slides.prefix(30) {
            var stack: [String] = [], paras: [String] = [], cur = "", inShape = false
            XMLScan.parse(z.text(s) ?? "") { e in
                switch e {
                case .start(let n, _, let c):
                    if n == "p:sp", stack.last == "p:spTree" { inShape = true; paras = [] }
                    if n == "a:p", !c { cur = "" }
                    if n == "a:br" { cur += "\u{b}" }
                    if !c { stack.append(n) }
                case .text(let t): if inShape, stack.last == "a:t" { cur += t }
                case .end(let n):
                    if n == "a:p" { paras.append(cur) }
                    if n == "p:sp", inShape { parts.append(paras.joined(separator: "\n")); inShape = false }
                    if stack.last == n { stack.removeLast() }
                }
                return true
            }
        }
        return (compact(parts.joined(separator: " ")), ["slides": .int(slides.count)])
    }

    // MARK: images and PDF
    static func pixelSize(_ path: String) -> (Int, Int)? {
        guard let d = FS.read(path, limit: 1 << 20) else { return nil }
        let b = [UInt8](d)
        func be(_ i: Int, _ n: Int) -> Int { i + n <= b.count ? b[i..<i + n].reduce(0) { $0 << 8 | Int($1) } : 0 }
        func le(_ i: Int, _ n: Int) -> Int { i + n <= b.count ? b[i..<i + n].reversed().reduce(0) { $0 << 8 | Int($1) } : 0 }
        if b.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return (be(16, 4), be(20, 4)) }
        if b.starts(with: Array("GIF8".utf8)) { return (le(6, 2), le(8, 2)) }
        if b.starts(with: Array("BM".utf8)) { return (le(18, 4), le(22, 4)) }
        if b.starts(with: [0xff, 0xd8]) {
            var i = 2
            while i + 9 < b.count, b[i] == 0xff {
                let m = b[i + 1]
                if (0xc0...0xcf).contains(m), m != 0xc4, m != 0xc8, m != 0xcc { return (be(i + 7, 2), be(i + 5, 2)) }
                i += 2 + be(i + 2, 2)
            }
        }
        return nil
    }
    #if canImport(PDFKit)
    static func pdf(_ path: String, _ ocr: Bool) -> (String, JSON) {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else { return ("", ["error": "unreadable"]) }
        if doc.isLocked, !doc.unlock(withPassword: "") { return ("", ["encrypted": 1]) }
        var meta: JSON = ["pages": .int(doc.pageCount)]
        let a = doc.documentAttributes ?? [:]
        if let t = a[PDFDocumentAttribute.titleAttribute] as? String, !t.isEmpty { meta["title"] = .string(t) }
        if let t = a[PDFDocumentAttribute.authorAttribute] as? String, !t.isEmpty { meta["author"] = .string(t) }
        if let t = a[PDFDocumentAttribute.creationDateAttribute] as? Date { meta["creationdate"] = .string(stamp("yyyy-MM-dd", t)) }
        var chunks: [String] = []
        for i in 0..<min(5, doc.pageCount) {
            guard let page = doc.page(at: i) else { continue }
            // Text that runs past the edge of the page still counts, so the page is widened for reading (in memory only).
            let r = page.bounds(for: .mediaBox), wide = r.insetBy(dx: -4 * max(r.width, 600), dy: -max(r.height, 800))
            page.setBounds(wide, for: .mediaBox); page.setBounds(wide, for: .cropBox)
            chunks.append(page.string ?? "")
            page.setBounds(r, for: .mediaBox); page.setBounds(r, for: .cropBox)
            if chunks.reduce(0, { $0 + $1.count }) > readCap { break }
        }
        var text = compact(chunks.joined(separator: " "))
        if ocr, text.isEmpty {
            for i in 0..<min(3, doc.pageCount) {
                guard let p = doc.page(at: i) else { continue }
                let r = p.bounds(for: .mediaBox), scale = min(3, 2400 / max(r.width, r.height, 1))
                let img = p.thumbnail(of: CGSize(width: r.width * scale, height: r.height * scale), for: .mediaBox)
                if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) { text += " " + recognise(cg) }
            }
            text = compact(text)
            if !text.isEmpty { meta["ocr"] = true }
        }
        return (text, meta)
    }
    private static func recognise(_ cg: CGImage) -> String {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
    static func image(_ path: String, _ ocr: Bool) -> (String, JSON) {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return ("", ["error": "unreadable"]) }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:], exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var meta: JSON = ["width": .int(w), "height": .int(h)]
        for (k, v) in [("DateTimeOriginal", exif[kCGImagePropertyExifDateTimeOriginal]), ("DateTime", tiff[kCGImagePropertyTIFFDateTime]),
                       ("Make", tiff[kCGImagePropertyTIFFMake]), ("Model", tiff[kCGImagePropertyTIFFModel]),
                       ("ImageDescription", tiff[kCGImagePropertyTIFFImageDescription])] {
            if let s = v as? String, !s.strip("\0 ").isEmpty { meta[k] = .string(s.strip("\0 ")) }
        }
        var out = describe(&meta, w, h)
        if ocr, let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let t = recognise(cg)
            if !t.isEmpty { out = compact(out + " " + t); meta["ocr"] = true }
        }
        return (out, meta)
    }
    #else
    static func pdf(_ path: String, _ ocr: Bool) -> (String, JSON) { ("", ["degraded": "PDF reading needs macOS"]) }
    static func image(_ path: String, _ ocr: Bool) -> (String, JSON) {
        guard let (w, h) = pixelSize(path) else { return ("", ["error": "unreadable"]) }
        var meta: JSON = ["width": .int(w), "height": .int(h)]
        return (describe(&meta, w, h), meta)
    }
    #endif
    private static func describe(_ meta: inout JSON, _ w: Int, _ h: Int) -> String {
        let when = meta["DateTimeOriginal"].str ?? meta["DateTime"].text
        if when.count >= 10 { meta["date"] = .string(when.cprefix(10).replacingOccurrences(of: ":", with: "-")) }
        let desc = ["ImageDescription", "Make", "Model"].compactMap { meta[$0].str }.joined(separator: " ")
        var text = "Image \(w)x\(h). \(desc)".trimmed
        if let d = meta["date"].str { text += " Taken \(d)." }
        return text
    }
}
