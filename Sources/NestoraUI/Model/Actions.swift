// What the buttons on the individual tabs do.
import SwiftUI
import NestoraCore

extension AppModel {
    // MARK: selection
    var pickedFile: FileNode? { if case .file(let id) = pick { return snap.tree?.byID[id] }; return nil }
    var planIndex: Int? { guard let f = pickedFile else { return nil }; return plan?.items.firstIndex { $0.src == f.rel } }
    func renamePicked() {
        guard case .file(let id) = pick, let f = pickedFile else {
            if case .folder(let path) = pick, !path.isEmpty { form = Form(title: "Rename folder", text: "The new name goes into the chosen proposal, not onto the disk.", fields: [FormField(label: "NAME", value: path.baseName)]) { [self] v in editProposal("Rename") { try $0.renameFolder(path, v[0]) } } }
            return
        }
        let now = snap.proposal?.targets[id]?.baseName ?? f.name
        form = Form(title: "Rename", text: "The new name goes into the chosen proposal, not onto the disk.", fields: [FormField(label: "NAME", value: now)]) { [self] v in editProposal("Rename") { try $0.renameFile(id, v[0]) } }
    }
    func movePicked() {
        let folders = (snap.proposal?.folders ?? []).map { ($0, $0) }
        guard !folders.isEmpty else { message = ("Move to", "Choose a proposal first. The move is made there, not on the disk."); return }
        switch pick {
        case .file(let id): form = Form(title: "Move to", fields: [FormField(label: "FOLDER", value: snap.proposal!.targets[id]?.parentRel ?? "", options: [("", "Top of the folder")] + folders), FormField(label: "OR NEW", hint: "a new folder path")]) { [self] v in editProposal("Move") { try $0.moveFile(id, v[1].trimmed.isEmpty ? v[0] : v[1].trimmed) } }
        case .folder(let p) where !p.isEmpty: form = Form(title: "Move folder", fields: [FormField(label: "INTO", value: "", options: [("", "Top of the folder")] + folders.filter { !$0.0.isUnder(p) })]) { [self] v in editProposal("Move") { try $0.moveFolder(p, v[0]) } }
        default: break
        }
    }
    func categoryPicked() {
        guard let f = pickedFile, let x = snap.facts[f.id], let ws else { return }
        form = Form(title: "Change category", note: f.name, text: "Used the next time a proposal is made.", fields: [FormField(label: "CATEGORY", value: x.para, options: FactRules.para.map { ($0, $0) }), FormField(label: "TOPIC", value: x.topic), FormField(label: "PROJECT", value: x.project)]) { [self] v in
            ws.facts[f.id]?.para = v[0]; ws.facts[f.id]?.topic = v[1]; ws.facts[f.id]?.project = v[2]; ws.facts[f.id]?.engine = "you"; ws.facts[f.id]?.confidence = 1; ws.facts[f.id]?.reason = "You chose this category."; refresh()
        }
    }

    // MARK: strategies
    var strategy: Strategy? { snap.strategies.first { $0.id == strategyID } ?? snap.strategies.first { $0.id == "para" } ?? snap.strategies.first }

    // MARK: exports
    func exportGraph() {
        guard let r = graphShows == "current" ? snap.current : snap.nodes[graphShows] else { return }
        if let d = Graph2D.draw(r, size: CGSize(width: 1400, height: 1000)).png(scale: 2) { save("folder-graph.png", d) }
    }
    func exportReport() {
        guard let t = snap.tree, let s = snap.stats else { return }
        let f = Report.formats[reportKind]
        attempt("Export") {
            if let p = snap.proposal { save("nestora-report.\(f)", try Report.write(t, p, snap.facts, f)) }
            else if f == "json" { save("nestora-report.json", s.json.pretty) }
            else if f == "csv" { save("nestora-report.csv", "kind,files,bytes\n" + s.kinds.map { "\($0.name),\($0.files),\($0.bytes)\n" }.joined()) }
            else { save("nestora-report.md", "# Folder report\n\n" + s.text + "\n") }
        }
    }

    // MARK: checks
    var sensitive: [(String, Int)] {
        let cats = ["Keys", "Credentials", "Identity", "Financial", "Medical", "Other"]
        var c = Counter()
        for i in plan?.items ?? [] where !i.sensitive.isEmpty { c.add(cats.contains(i.sensitive) ? i.sensitive : "Other") }
        return cats.map { ($0, c[$0]) }
    }
    var reportOnly: Int { let s = plan?.report["sensitive"] ?? [:]; return count(s["report_only"]) + count(s["weak"]) + count(s["ai_report_only"]) }
    func count(_ j: JSON) -> Int { j.int ?? (j.arr.isEmpty ? j.obj.values.reduce(0) { $0 + max($1.int ?? 0, $1.arr.count) } : j.arr.count) }
    var clutter: [(String, Int)] { let r = plan?.report ?? [:]; return [("System junk files", count(r["junk"])), ("Zero-byte files", count(r["zero_byte"])), ("Empty folders", count(r["empty"])), ("Names rules cannot fix", count(r["unfixable"]) + count(r["name_taken"]))] }
    func useTrash(_ on: Bool) {
        let go = { [self] in identical = on ? "trash" : "consolidate"; tidy() }
        if !on { go(); return }
        form = Form(title: "Move extra copies to Trash", text: "For this run only. Each extra copy is checked again byte for byte against the copy that stays, and still needs your review. The next run uses _Duplicates again.", ok: "Use Trash for this run") { _ in go() }
    }
    func suggestStrays() { let method = strayMeaning ? "embeddings" : "names"; tidy { $0.stray = true; $0.strayMethod = method } }

    // MARK: naming and rules
    var saved: NamingConvention { (try? NamingConvention(json: settings["naming"])) ?? NamingConvention() }
    func resetNaming() { draft = (try? NamingConvention(preset: "keep")) ?? NamingConvention(); saveNaming() }
    func saveNaming() { attempt("Naming") { var c = draft; try c.validate(); settings.set("naming", c.json); draft = c; activity.add(.info, "Naming saved: \(c.label).") } }
    func editTemplate() { form = Form(title: "Naming template", text: "Words you can use: " + Naming.tokens.map { "{\($0)}" }.joined(separator: " "), fields: [FormField(label: "TEMPLATE", value: draft.template)]) { [self] v in var c = draft; c.template = v[0].trimmed; c.preset = "custom"; try c.validate(); draft = c } }
    func suggestTitles() { run("Suggest titles", { w, op in _ = try w.suggestNames(op) }) }
    func addRule(_ at: Int? = nil) {
        guard let ws else { message = ("Rules", "Open a folder first."); return }
        let r = at.map { ws.rules[$0] }, c = r?.conditions.first, a = r?.actions.first
        let to = a.map { $0.type == "move" ? $0.to : $0.type == "rename" ? $0.template : $0.value } ?? ""
        form = Form(title: at == nil ? "Add rule" : "Edit rule", text: "Rules only propose. The first rule that matches wins.", fields: [
            FormField(label: "NAME", value: r?.name ?? ""), FormField(label: "WHEN", value: c?.field ?? "name", options: UserRule.fields.map { ($0, $0) }), FormField(label: "TEST", value: c?.op ?? "contains", options: UserRule.ops.map { ($0, $0) }), FormField(label: "VALUE", value: c.map { $0.value.str ?? $0.value.canonical } ?? ""),
            FormField(label: "DO", value: a?.type ?? "move", options: UserRule.actionTypes.map { ($0, $0) }), FormField(label: "TO", value: to, hint: "folder, new name or tag")]) { [self] v in
                var n = UserRule(name: v[0].isEmpty ? "Rule" : v[0], conditions: [.init(field: v[1], op: v[2], value: .string(v[3]))], actions: [.init(type: v[4], to: v[4] == "move" ? v[5] : "", template: v[4] == "rename" ? v[5] : "", value: v[4] == "tag" ? v[5] : "")])
                if let r { n.conditions += r.conditions.dropFirst(); n.actions += r.actions.dropFirst(); n.any = r.any; n.stop = r.stop; n.enabled = r.enabled }   // parts this form does not show are kept
                try n.validate()
                if let i = at { ws.rules[i] = n } else { ws.rules.append(n) }
                ws.saveRules(); refresh()
            }
    }
    func toggleRule(_ i: Int) { ws?.rules[i].enabled.toggle(); ws?.saveRules(); touch() }
    func removeRule(_ i: Int) { ws?.rules.remove(at: i); ws?.saveRules(); touch() }
    func loadRules() { let p = NSOpenPanel(); p.allowedContentTypes = [.json]; if p.runModal() == .OK, let u = p.url { attempt("Load rules") { guard let j = JSON.load(u.path) else { throw NestoraError(.invalid, "That file is not JSON.") }; let r = try (j.arr.isEmpty ? j["rules"].arr : j.arr).map { try UserRule(json: $0) }; ws?.rules += r; ws?.saveRules() }; touch() } }
    func exampleRules() { guard let ws else { return }; let have = Set(ws.rules.map(\.name)); ws.rules += UserRule.examples.arr.compactMap { try? UserRule(json: $0) }.filter { !have.contains($0.name) }; ws.saveRules(); touch() }
    func rulePack() {
        form = Form(title: "Rules-first pack", note: "YAML", text: "Sorts by these rules before any model. The result is always a plan to review.", fields: [FormField(label: "RULES", value: FS.text(RulePack.userPath) ?? RulePack.defaultText, tall: true)], ok: "Save and propose") { [self] v in
            _ = try RulePack(v[0], name: "mine"); try FS.mkdirs(RulePack.userPath.parentRel); try FS.writePrivate(RulePack.userPath, v[0], mode: 0o600); if snap.tree != nil { DispatchQueue.main.async { self.rulesFirst() } }
        }
    }
    func learn() { guard let ws else { return }; attempt("Learned rules") { let n = try ws.learn(); message = ("Learned rules", n == 0 ? "No new corrections to learn from in this plan." : "\(n) rules were learned from your edits.") } }

    // MARK: settings
    func showSettings() { settings.save(); NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: settings.path)]) }
    func askReset() { form = Form(title: "Reset settings", text: "Every setting goes back to its first value. Your folders, plans and history are not touched.", ok: "Reset") { [self] _ in settings.reset(); chooseTheme(settings["theme"].text); draft = saved; touch() } }
    func useModel(_ s: ModelServer.Found, _ model: String) { settings.set("llm.model", .string(model)); settings.set("llm.endpoint", .string(s.url)); settings.set("llm.rules_only", .bool(false)); touch() }
    func addServer() {
        form = Form(title: "Model servers", text: "Leave a line empty to use its usual address. Only this Mac or an address on your own network is accepted.", fields: [FormField(label: "OLLAMA", value: settings["llm.ollama_url"].text, hint: ModelServer.ollamaDefault), FormField(label: "LM STUDIO", value: settings["llm.lmstudio_url"].text, hint: ModelServer.studioDefault), FormField(label: "ANOTHER MAC", value: settings["llm.lan_url"].text, hint: "http://name.local:11434")], ok: "Save and test") { [self] v in
            for u in v where !u.trimmed.isEmpty { _ = try LocalOnly.check(u.trimmed) }
            for (k, u) in zip(["ollama_url", "lmstudio_url", "lan_url"], v) { settings.set("llm." + k, .string(u.trimmed)) }
            checkServers()
        }
    }
    func testServers() { checkServers(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.objectWillChange.send() } }
    /// A rough guide from the size in the model's own name, for the memory in this Mac.
    func fits(_ n: String) -> (String, Tone) {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard let r = n.lowercased().range(of: #"\d+(\.\d+)?(?=b\b)"#, options: .regularExpression), let b = Double(n[r]) else { return ("size unknown", .muted) }
        return b * 0.65 + 1.5 < gb * 0.7 ? ("fits", .good) : ("too large", .bad)
    }
    func rebuildParts(_ by: String) { guard let ws else { return }; settings.set("partition.mode", .string(by)); if let q = snap.parts { attempt("Parts") { try Partition.rebuild(ws.root, by: by, maxFiles: q.maxFiles).save() }; refresh() } }
    func askDeep() { form = Form(title: "Start a deep scan", text: "This suggests a new PARA home for every file. It is a full restructure, so read the plan with care. Nothing moves until you review, finalise, rehearse and apply it.", fields: [FormField(label: "CONFIDENCE", value: String(format: "%.2f", settings["deep.threshold"].num ?? 0.7))], ok: "Start") { [self] v in guard let t = Double(v[0]), (0...1).contains(t) else { throw NestoraError(.invalid, "Confidence is a number from 0 to 1.") }; settings.set("deep.threshold", .double(t)); deepScan() } }
    func askSbPara() {
        guard SbPara.find(settings) != nil else { message = ("sb-para is optional", SbPara.guidance); return }
        form = Form(title: "sb-para", text: "Read-only commands run at once. Commands that change your vault run only when you type YES.", fields: [FormField(label: "COMMAND", value: "list", options: SbPara.commands.map { ($0, $0 + (SbPara.writes.contains($0) ? " (changes your vault)" : " (read only)")) }), FormField(label: "NUMBER", hint: "for apply"), FormField(label: "APPROVE", hint: "YES to allow a change")], ok: "Run") { [self] v in
            let n = Int(v[1].trimmed), ok = v[2].trimmed == "YES"
            if SbPara.writes.contains(v[0]), !ok { throw NestoraError(.safety, "\(v[0]) changes your vault. Type YES to allow it.") }
            var out = ""
            let s = settings
            run("sb-para", { w, op in let r = try SbPara.run(v[0], number: n, approved: ok, s, avoid: [w.root], op: op); out = "Exit code \(r.code)\n\n" + r.output.suffix(3000) }) { [self] in message = ("sb-para \(v[0])", out) }
        }
    }
    var helper: String { Bundle.main.bundlePath + "/Contents/Helpers/nestoractl" }
    /// A link in the user's own bin folder. No administrator password is needed.
    func installHelper() {
        let dir = FS.home + "/.local/bin", link = dir + "/nestora"
        form = Form(title: "Install the command-line helper", text: "This makes a link at ~/.local/bin/nestora to the helper inside Nestora. No password is needed. If Terminal does not find it, add ~/.local/bin to your PATH.", ok: "Install") { [self] _ in
            guard !["/Volumes/", "/private/var/", "/AppTranslocation/"].contains(where: helper.contains) else { throw NestoraError(.missing, "Move Nestora to your Applications folder first, then open it from there. A link to the disk image would stop working.") }
            guard FS.isFile(helper) else { throw NestoraError(.missing, "The helper is part of the Nestora app. Open Nestora from its installed place and try again.") }
            try FS.mkdirs(dir)
            if FS.lexists(link) {
                guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: link), to.hasSuffix("/nestoractl") else { throw NestoraError(.safety, "~/.local/bin/nestora already exists and is something else. It was left as it is.") }
                try FileManager.default.removeItem(atPath: link)
            }
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: helper); message = ("Helper installed", "Open Terminal and type: nestora help")
        }
    }
    func doctor() { message = ("Check this Mac", Doctor.run(settings).map { "\($0.state == .ok ? "✓" : $0.state == .optional ? "○" : "!") \($0.title): \($0.detail)" + ($0.state == .ok || $0.help.isEmpty ? "" : "\n   \($0.help)") }.joined(separator: "\n")) }
}
