// Hand-off: an approved, hash-verified copy of what a PARA plan accepted, for you to place by hand. Vaults are never written.
import Foundation

public struct Manifest {
    public struct Entry { public var id: String, kind: String, area: String, rel: String, para: String, sha256: String, size: Int, destination: String, reason: String }
    public var hash: String, entries: [Entry], json: JSON
}
public enum Handoff {
    public static func manifest(_ plan: ReviewPlan, _ approved: String, _ s: Settings) throws -> Manifest {
        let large = s["handoff.large_mb"].num ?? 25, vault = s["handoff.vault"].text, filesDir = s["handoff.files_dir"].text
        var es: [Manifest.Entry] = []
        for i in try plan.verify(approved) where i.kind != "dir" && !i.deletes {
            let md = !i.isUnit && Double(i.size) <= large * 1_000_000 && ["md", "markdown"].contains(i.ext.lowercased())
            let why = i.isUnit ? "project folder: files folder, kept whole" : md ? "Markdown: vault" : Double(i.size) > large * 1_000_000 ? "over \(general(large)) MB: files folder" : "not Markdown: files folder"
            let base = md ? (vault.isEmpty ? "<vault>" : vault) : (filesDir.isEmpty ? "<files folder>" : filesDir)
            es.append(.init(id: i.id, kind: i.kind, area: md ? "vault" : "files", rel: i.dest, para: i.para, sha256: i.sha256, size: i.size, destination: base.rstrip("/") + "/" + i.dest, reason: why))
        }
        es.sort { $0.area == $1.area ? cpLess($0.rel.lowercased(), $1.rel.lowercased()) : cpLess($0.area, $1.area) }
        var body: JSON = ["version": 1, "plan_hash": .string(plan.hash), "vault": .string(vault), "files_dir": .string(filesDir), "front_matter": .bool(s["handoff.front_matter"].flag ?? false), "large_mb": .double(large),
            "entries": .array(es.map { ["id": .string($0.id), "kind": .string($0.kind), "area": .string($0.area), "rel": .string($0.rel), "para": .string($0.para), "sha256": .string($0.sha256), "size": .int($0.size), "destination": .string($0.destination), "reason": .string($0.reason)] })]
        let h = Hash.sha256(body.canonical)
        body["hash"] = .string(h)
        return Manifest(hash: h, entries: es, json: body)
    }
    static func approve(_ m: Manifest, _ a: String) throws {
        let a = a.trimmed.lowercased()
        if a.count < 12 || !m.hash.hasPrefix(a) { throw NestoraError(.approval, "Not approved: confirm the manifest hash first (at least its first 12 characters). Nothing was written.") }
    }
    public static func export(_ plan: ReviewPlan, _ planHash: String, approve a: String, _ s: Settings) throws -> (folder: String, count: Int) {
        let m = try manifest(plan, planHash, s)
        try approve(m, a)
        if m.entries.isEmpty { throw NestoraError(.invalid, "The reviewed plan accepts nothing; nothing to export.") }
        let want = s["handoff.staging"].text, stage = try PathCheck.check(want.isEmpty ? AppPaths.cache + "/export" : want, .staging, avoid: [plan.root, s["handoff.vault"].text, s["handoff.files_dir"].text].filter { !$0.isEmpty })
        let batch = "\(stage)/nestora-export-\(stamp("yyyyMMdd-HHmmss"))-\(m.hash.cprefix(12))", root = FS.resolve(plan.root), by = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, $0) })
        try FS.mkdirs(batch, mode: 0o700)
        var lines = ["# Placement list", "", "Copy each item by hand. Markdown goes into the vault; everything else into your files folder.", "Nothing here has been written to your vault.", ""]
        for e in m.entries {
            let i = by[e.id]!, src = try Apply.inside(root, i.src), dst = try Apply.inside(batch, "\(e.area)/\(e.rel)")
            if FS.lexists(dst) { throw NestoraError(.safety, "An export target exists already for item \(i.id).") }
            try FS.mkdirs(dst.parentRel, mode: 0o700)
            try FS.copy(src, dst)
            let ok = i.isUnit ? Projects.digest(dst).sha == i.sha256 : try Hash.file(dst) == i.sha256
            if !ok { throw NestoraError(.changed, "Item \(i.id) changed since the review; the export is incomplete. Scan and review again.") }
            if !i.isUnit { FS.chmod(dst, 0o600) }
            if e.area == "vault", s["handoff.front_matter"].flag ?? false, let t = FS.text(dst) {
                let f = [("title", Names.splitExt(e.rel.baseName).stem.replacingOccurrences(of: "-", with: " ")), ("created", stamp("yyyy-MM-dd")), ("para", i.para), ("subfolder", i.subfolder), ("original_name", i.oldName), ("sha256", i.sha256), ("source", "manual")].map { "\($0.0): \(JSON.quote($0.1))\n" }.joined() + "tags: []\n"
                try FS.writePrivate(dst, t.hasPrefix("---\n") ? "---\n" + f + String(t.dropFirst(4)) : "---\n\(f)---\n\(t)")
            }
            lines.append("- \(e.area)/\(e.rel)\(i.isUnit ? "/" : "")  ->  \(e.destination)")
        }
        try FS.writePrivate(batch + "/PLACEMENT.md", lines.joined(separator: "\n") + "\n")
        try FS.writePrivate(batch + "/nestora-manifest.json", m.json.pretty)
        return (batch, m.entries.count)
    }
}

/// The optional sb-para tool, if you have it. It is never bundled, and commands that change anything need approval.
public enum SbPara {
    public static let commands = ["propose", "list", "apply", "pull", "cleanup"], writes: Set = ["apply", "pull", "cleanup"]
    public static func find(_ s: Settings) -> String? {
        let p = s["sbpara.path"].text
        let c = p.isEmpty ? (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { $0 + "/sb-para" } : [FS.resolve(p)]
        return c.first { FS.isFile($0) && FileManager.default.isExecutableFile(atPath: $0) }
    }
    public static let guidance = "sb-para was not found. It is optional and not part of Nestora. If you use it, enter its full path in Settings or put it on your PATH."
    public static func run(_ command: String, number: Int? = nil, approved: Bool, _ s: Settings, avoid: [String] = [], op: Operation? = nil) throws -> (code: Int, output: String) {
        if !commands.contains(command) { throw NestoraError(.invalid, "Unknown sb-para command '\(command)'. Use one of \(commands.joined(separator: ", ")).") }
        if writes.contains(command), !approved { throw NestoraError(.approval, "sb-para \(command) changes files, so it needs the hand-off manifest hash first. Nothing was run.") }
        if command == "apply" ? (number ?? 0) < 1 : number != nil { throw NestoraError(.invalid, "Only 'apply' takes a proposal number, and it needs one.") }
        guard let exe = find(s) else { throw NestoraError(.missing, guidance) }
        let want = s["sbpara.staging"].text, stage = try PathCheck.check(want.isEmpty ? AppPaths.cache + "/sb-para-staging" : want, .staging, avoid: avoid), remote = s["sbpara.remote"].text.isEmpty ? stage : s["sbpara.remote"].text
        if remote.contains(":"), !(s["sbpara.allow_ssh"].flag ?? false) { throw NestoraError(.refused, "The sb-para remote contains ':', which means another computer over SSH. Refused unless you allow it in Settings.") }
        try FS.mkdirs(stage, mode: 0o700)
        let p = Process(), pipe = Pipe(), g = SwapGuard(settings: s)
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = [command] + (number.map { [String($0)] } ?? []); p.currentDirectoryURL = URL(fileURLWithPath: stage)
        p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasSuffix("_API_KEY") }.merging(["SB_PARA_STAGING": stage, "SB_PARA_REMOTE": remote]) { $1 }
        p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let end = Date().addingTimeInterval(s["sbpara.timeout"].num ?? 300), box = OutputBox()
        DispatchQueue.global().async { box.data = pipe.fileHandleForReading.readDataToEndOfFile(); box.done.signal() }
        while p.isRunning {
            Thread.sleep(forTimeInterval: 0.1)
            if op?.cancelled == true || Date() > end || g.check() == .stop { p.terminate(); throw NestoraError(op?.cancelled == true ? .cancelled : .model, op?.cancelled == true ? "Cancelled." : "sb-para was stopped (time limit or swap protection).") }
        }
        _ = box.done.wait(timeout: .now() + 2)
        return (Int(p.terminationStatus), String(decoding: box.data, as: UTF8.self).split(whereSeparator: \.isNewline).suffix(8).joined(separator: "\n"))
    }
    private final class OutputBox: @unchecked Sendable { var data = Data(); let done = DispatchSemaphore(value: 0) }
}
