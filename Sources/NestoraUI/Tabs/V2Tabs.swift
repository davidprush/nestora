// Nestora 2.0.0 consolidated views: 3-stage Dedupe & Clean, FSEvents Watch & Conflict Policies, and Precision AI & Budgets.
// Uses only the locked 89e7725 Palette tokens — zero color, background, or blur changes.
import SwiftUI
import NestoraCore

/// 3-Stage Large-Directory Deduplication & Perceptual Similarity view (Dedupe & Clean -> Duplicates).
struct DuplicatesTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel

    var body: some View {
        let report = m.plan?.report["identical"]
        let totals = report?["totals"]
        let groups = report?["groups"].arr ?? []
        let similarCount = m.snap.similar.count
        let stage1In = totals?["stage1_in"].int ?? (m.snap.tree?.files.count ?? 0)
        let stage1Out = totals?["stage1_out"].int ?? 0
        let stage2Out = totals?["stage2_out"].int ?? 0
        let reclaim = totals?["bytes"].int ?? 0
        let hits = totals?["cache_hits"].int ?? 0
        let misses = totals?["cache_misses"].int ?? 0
        let hitPct = (hits + misses) > 0 ? (hits * 100 / (hits + misses)) : 0
        let workers = Identical.defaultWorkers()

        VStack(alignment: .leading, spacing: 10) {
            // 3-stage pipeline summary cards
            HStack(spacing: 8) {
                stageCard(
                    title: "STAGE 1 · SIZE BUCKETS",
                    value: "\(stage1In) → \(stage1Out)",
                    detail: stage1In > 0 ? "\(max(0, 100 - stage1Out * 100 / max(1, stage1In)))% eliminated in O(N)" : "Waiting for scan",
                    tone: .good
                )
                stageCard(
                    title: "STAGE 2 · 64KB HEAD+TAIL",
                    value: "\(stage1Out) → \(stage2Out)",
                    detail: "Bounded parallel (\(workers) workers)",
                    tone: .cyan
                )
                stageCard(
                    title: "STAGE 3 · SHA-256 + dHASH",
                    value: "\(groups.count) Groups · \(sizeText(reclaim))",
                    detail: hits + misses > 0 ? "SQLite cache: \(hitPct)% hit · \(similarCount) similar" : "SQLite cache ready · \(similarCount) similar",
                    tone: .plum
                )
            }

            // Duplicate groups table
            Box {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("KEEPER FILE").font(.mono(10.8, .semibold)).foregroundStyle(p.mu).frame(maxWidth: .infinity, alignment: .leading)
                        Text("COPIES").font(.mono(10.8, .semibold)).foregroundStyle(p.mu).frame(width: 60, alignment: .leading)
                        Text("RECLAIM").font(.mono(10.8, .semibold)).foregroundStyle(p.mu).frame(width: 84, alignment: .leading)
                        Text("KEEPER REASON").font(.mono(10.8, .semibold)).foregroundStyle(p.mu).frame(width: 185, alignment: .leading)
                        Text("MATCH").font(.mono(10.8, .semibold)).foregroundStyle(p.mu).frame(width: 92, alignment: .trailing)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    p.bd.frame(height: 0.5)

                    if groups.isEmpty && m.snap.similar.isEmpty {
                        VStack(spacing: 6) {
                            Text("No duplicate groups found yet.")
                                .font(.ui(13, .semibold)).foregroundStyle(p.tx)
                            Text("Click Scan Duplicates to run the 3-stage bounded-parallel SHA-256 and perceptual similarity pass.")
                                .font(.ui(12)).foregroundStyle(p.t2)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        let rows: [(id: String, file: String, copies: String, reclaim: String, reclaimTone: Tone, reason: String, badge: String, badgeTone: Tone)] =
                            groups.enumerated().map { idx, g in
                                let members = g["members"].strings
                                let size = g["size"].int ?? 0
                                let reportOnly = g["report_only"].flag ?? false
                                let extras = max(0, members.count - 1)
                                return ("g\(idx)", g["keeper"].text, "\(members.count)x", reportOnly ? "Report only" : sizeText(size * extras), reportOnly ? .warn : .plum, g["reason"].text, reportOnly ? "Protected" : "SHA-256", reportOnly ? .warn : .good)
                            } + m.snap.similar.prefix(25).enumerated().map { idx, sim in
                                ("s\(idx)", sim.first ?? "", "\(sim.count)x", "Review", .cyan, "Near-duplicate name / dHash", "Similar", .plum)
                            }
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                                    HStack {
                                        Text(row.file).font(.ui(12.4, row.badge == "SHA-256" ? .medium : .regular)).foregroundStyle(p.tx).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                                        Text(row.copies).font(.mono(11.5)).foregroundStyle(p.t2).frame(width: 60, alignment: .leading)
                                        Text(row.reclaim).font(.mono(11.5, .medium)).foregroundStyle(p.tone(row.reclaimTone)).frame(width: 84, alignment: .leading)
                                        Text(row.reason).font(.ui(11.8)).foregroundStyle(p.t2).lineLimit(1).truncationMode(.tail).frame(width: 185, alignment: .leading)
                                        Pill(row.badgeTone, row.badge).frame(width: 92, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 27.5)
                                    .background(idx % 2 == 1 ? p.sf.opacity(0.28) : Color.clear)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Safety footer matching prototype
            Box {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Action: Consolidate extras to _Duplicates/ (fully undoable).")
                            .font(.ui(12.2, .semibold)).foregroundStyle(p.tx)
                        Text("Permanent delete remains CLI-only (nestoractl) behind a typed confirmation phrase. Hardlinks and protected repos are never touched.")
                            .font(.ui(11.4)).foregroundStyle(p.t2)
                    }
                    Spacer()
                    Btn("Stage Consolidation Plan", "", .primary) { m.tidy() }.disabled(!m.ready)
                }
            }
        }
    }

    private func stageCard(title: String, value: String, detail: String, tone: Tone) -> some View {
        Box {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.mono(10.2, .semibold)).foregroundStyle(p.mu)
                Text(value).font(.ui(14, .bold)).foregroundStyle(p.tx)
                Text(detail).font(.mono(10.8)).foregroundStyle(p.tone(tone)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// FSEvents Watchers, Quiet-Period Debounce, Conflict Policies, and Automation Guardrails (Rules & Watch -> Watch & Sched).
struct WatchTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel

    var body: some View {
        let debounce = Int((m.settings["watch_debounce_s"].num ?? 15).rounded())
        VStack(alignment: .leading, spacing: 10) {
            // FSEvents watcher card
            Box {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("FSEvents Watchers & Quiet-Period Debounce").font(.ui(13.5, .semibold)).foregroundStyle(p.tx)
                        Spacer()
                        Pill(m.isWatching ? .good : .plain, m.isWatching ? "1 Active · 0% Idle CPU (\(m.watchBackend))" : "Idle · \(m.watchBackend) Ready")
                    }
                    p.bd.frame(height: 0.5)
                    HStack {
                        Text("WATCHED FOLDER").font(.mono(10.5, .semibold)).foregroundStyle(p.mu).frame(maxWidth: .infinity, alignment: .leading)
                        Text("DEBOUNCE").font(.mono(10.5, .semibold)).foregroundStyle(p.mu).frame(width: 110, alignment: .leading)
                        Text("MODE").font(.mono(10.5, .semibold)).foregroundStyle(p.mu).frame(width: 165, alignment: .leading)
                        Text("STATUS").font(.mono(10.5, .semibold)).foregroundStyle(p.mu).frame(width: 100, alignment: .trailing)
                    }
                    HStack {
                        Text(m.ws?.root.baseName ?? "No folder open").font(.ui(12.5, .medium)).foregroundStyle(p.tx).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(debounce) s quiet").font(.mono(11.5)).foregroundStyle(p.t2).frame(width: 110, alignment: .leading)
                        Text("Dry-Run + Suggest Tidy").font(.ui(12)).foregroundStyle(p.t2).frame(width: 165, alignment: .leading)
                        Pill(m.isWatching ? .good : .plain, m.isWatching ? "Watching" : "Paused").frame(width: 100, alignment: .trailing)
                    }
                    .frame(height: 27.5)
                    p.bd.frame(height: 0.5)
                    HStack(spacing: 8) {
                        Text("Quiet-period debounce:").font(.ui(12)).foregroundStyle(p.t2)
                        Segments(["5 s", "15 s", "30 s", "60 s"], [5, 15, 30, 60].firstIndex(of: debounce) ?? 1) { idx in
                            let val = [5.0, 15.0, 30.0, 60.0][idx]
                            m.settings.set("watch_debounce_s", .double(val))
                            if m.isWatching { m.setWatch(true) }
                            m.objectWillChange.send()
                        }
                        Spacer()
                        Btn(m.isWatching ? "Stop Watcher" : "Start FSEvents Watcher", "", .primary) { m.setWatch(!m.isWatching) }.disabled(m.ws == nil)
                    }
                }
            }

            // Explicit Conflict Policy card
            Box {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Explicit Conflict Policy").font(.ui(13.5, .semibold)).foregroundStyle(p.tx)
                        Spacer()
                        Pill(.warn, "ACTIVE: \(m.conflictPolicy.label.uppercased())")
                    }
                    Text("Controls how Nestora handles a destination file that already exists. Files are never silently overwritten or deleted — superseded files move to _Conflicts/ with full undo.")
                        .font(.ui(12)).foregroundStyle(p.t2)
                    HStack(spacing: 6) {
                        ForEach(ConflictPolicy.allCases, id: \.self) { pol in
                            let selected = m.conflictPolicy == pol
                            Button { m.setConflictPolicy(pol) } label: {
                                Text(pol.label)
                                    .font(.ui(12, selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? (p.mac ? .white : p.ac) : p.t2)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? (p.mac ? p.ac : p.ac.opacity(0.16)) : p.sf.opacity(0.4)))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(selected ? p.ac : p.bd, lineWidth: 0.5))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }

            // Automation Guardrails & Circuit Breakers
            Box {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Automation Guardrails & Circuit Breakers").font(.ui(13.5, .semibold)).foregroundStyle(p.tx)
                    HStack(spacing: 8) {
                        guardrail("IGNORE RULES", ".dirlumeignore honored", "\(m.snap.ignore.count) active patterns", .good)
                        guardrail("DOWNLOAD SAFETY", "Skips .download / .part", "Never moves partial transfers", .cyan)
                    }
                    HStack(spacing: 8) {
                        guardrail("PERMANENT DELETE", "CLI-only + typed confirmation", "Disabled in GUI by design", .bad)
                        guardrail("UNDO JOURNAL", "Atomic journal rollback", "\(m.snap.history.count) recorded batch(es)", .accent)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func guardrail(_ label: String, _ title: String, _ detail: String, _ tone: Tone) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.mono(10, .semibold)).foregroundStyle(p.mu)
            Text(title).font(.ui(12.4, .semibold)).foregroundStyle(p.tone(tone))
            Text(detail).font(.ui(11.3)).foregroundStyle(p.t2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.sf.opacity(0.38)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(p.bd, lineWidth: 0.5))
    }
}

/// Precision AI Optimization & Automation control center (AI & Budgets tab: Routing | Budgets & Cache | Privacy).
struct AIBudgetsTab: View {
    @Environment(\.pal) private var p
    @ObservedObject var m: AppModel

    var body: some View {
        let cfg = m.aiBudgetConfig
        let snap = m.aiBudgetSnapshot
        let sub = m.currentSubTab

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                if sub == 0 || sub == 1 {
                    // Provider & Per-Stage Model Routing (shown on Routing)
                    if sub == 0 {
                        Box {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("PROVIDER & PER-STAGE MODEL ROUTING").font(.mono(11, .semibold)).foregroundStyle(p.mu)
                                    Spacer()
                                    Pill(.good, "ZERO-AI FALLBACK ALWAYS READY")
                                }
                                HStack(spacing: 8) {
                                    infoCell("PROVIDER PROFILE", m.flag("llm.rules_only") ? "Deterministic Rules Only" : "Local OpenAI-Compat (Loopback)", .good)
                                    infoCell("ENDPOINT (LOCAL-ONLY)", m.settings["llm.endpoint"].text.isEmpty ? "http://127.0.0.1:11434" : m.settings["llm.endpoint"].text, .accent)
                                }
                                HStack(spacing: 8) {
                                    infoCell("STAGE 1 · FAST CLASSIFIER", m.settings["ai.stage1_model"].text.isEmpty ? "Rules-first (0 tokens)" : m.settings["ai.stage1_model"].text, .cyan)
                                    infoCell("STAGE 2 · RENAME & SUMMARY", m.settings["llm.model"].text.isEmpty ? "Optional local model" : m.settings["llm.model"].text, .plum)
                                }
                                HStack {
                                    Btn2(on: m.flag("llm.rules_only"), "Deterministic no-model mode (rules only, 0 tokens)") { m.toggle("llm.rules_only") }
                                    Spacer()
                                    Btn("Detect local servers") { m.checkServers() }.disabled(m.stand != nil)
                                }
                            }
                        }
                    }

                    // Hard Token & Call Budget Circuit Breakers + SQLite Content-Hash Cache
                    Box {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text("HARD TOKEN & CALL BUDGET CIRCUIT BREAKERS").font(.mono(11, .semibold)).foregroundStyle(p.mu)
                                Spacer()
                                Pill(.cyan, "SQLITE CONTENT-HASH CACHE")
                            }
                            HStack(spacing: 12) {
                                budgetMeter(
                                    label: "PER-RUN TOKEN CAP",
                                    used: snap.runTokens,
                                    cap: cfg.perRunTokens,
                                    unit: "tok",
                                    tone: .good
                                )
                                budgetMeter(
                                    label: "DAILY TOKEN CAP",
                                    used: snap.dailyTokens,
                                    cap: cfg.dailyTokens,
                                    unit: "tok",
                                    tone: .accent
                                )
                            }
                            HStack(spacing: 12) {
                                budgetMeter(
                                    label: "PER-RUN CALL CAP",
                                    used: snap.runCalls,
                                    cap: cfg.perRunCalls,
                                    unit: "calls",
                                    tone: .cyan
                                )
                                budgetMeter(
                                    label: "DAILY CALL CAP",
                                    used: snap.dailyCalls,
                                    cap: cfg.dailyCalls,
                                    unit: "calls",
                                    tone: .plum
                                )
                            }
                            p.bd.frame(height: 0.5)
                            HStack(spacing: 10) {
                                Text("Per-run cap:").font(.ui(12)).foregroundStyle(p.t2)
                                Segments(["5k", "15k", "50k"], [5000, 15000, 50000].firstIndex(of: cfg.perRunTokens) ?? 1) { i in
                                    m.setAIConfig("per_run_tokens", .int([5000, 15000, 50000][i]))
                                }
                                Text("Daily cap:").font(.ui(12)).foregroundStyle(p.t2)
                                Segments(["50k", "100k", "250k"], [50000, 100000, 250000].firstIndex(of: cfg.dailyTokens) ?? 1) { i in
                                    m.setAIConfig("daily_tokens", .int([50000, 100000, 250000][i]))
                                }
                                Spacer()
                                Btn2(on: cfg.cacheEnabled, "Content-hash cache") {
                                    m.setAIConfig("cache_enabled", .bool(!cfg.cacheEnabled))
                                }
                            }
                            HStack {
                                Text("Cached responses: \(m.aiCacheCount) entries (keyed by SHA-256 + prompt + model)")
                                    .font(.mono(11.2)).foregroundStyle(p.t2)
                                Spacer()
                                Text("Tokens saved: ~\(snap.tokensSaved)")
                                    .font(.mono(11.2, .semibold)).foregroundStyle(p.gn)
                            }
                        }
                    }

                    // Confidence Threshold Gating
                    Box {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("CONFIDENCE THRESHOLD GATING").font(.mono(11, .semibold)).foregroundStyle(p.mu)
                                Spacer()
                                Pill(.good, String(format: "AUTO-APPLY ≥ %.2f", cfg.confidenceThreshold))
                            }
                            // Visual threshold bar
                            GeometryReader { geo in
                                let w = max(1, geo.size.width)
                                ZStack(alignment: .leading) {
                                    Capsule().fill(LinearGradient(colors: [p.rd, p.am, p.gn], startPoint: .leading, endPoint: .trailing)).frame(height: 6)
                                    Circle().fill(p.tx).frame(width: 12, height: 12).offset(x: CGFloat(cfg.confidenceThreshold) * (w - 12))
                                }
                            }.frame(height: 14)
                            HStack {
                                Text(String(format: "< %.2f Hold / Skip", cfg.minReviewConfidence)).font(.mono(10.8)).foregroundStyle(p.rd)
                                Spacer()
                                Text(String(format: "%.2f–%.2f Route to Review Sheet", cfg.minReviewConfidence, max(0, cfg.confidenceThreshold - 0.01))).font(.mono(10.8)).foregroundStyle(p.am)
                                Spacer()
                                Text(String(format: "≥ %.2f Auto-Accept", cfg.confidenceThreshold)).font(.mono(10.8)).foregroundStyle(p.gn)
                            }
                            HStack(spacing: 10) {
                                Text("Threshold:").font(.ui(12)).foregroundStyle(p.t2)
                                Segments(["0.75", "0.85", "0.92"], [0.75, 0.85, 0.92].firstIndex(where: { abs($0 - cfg.confidenceThreshold) < 0.02 }) ?? 1) { i in
                                    m.setAIConfig("confidence_threshold", .double([0.75, 0.85, 0.92][i]))
                                }
                                Spacer()
                                Btn2(on: cfg.autoApplyAboveThreshold, "Auto-accept above threshold (never deletes)") {
                                    m.setAIConfig("auto_apply_above_threshold", .bool(!cfg.autoApplyAboveThreshold))
                                }
                            }
                        }
                    }
                }

                // Privacy & Payload Redaction Scope (shown on Privacy and Routing)
                if sub == 2 || sub == 0 {
                    Box {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("PRIVACY & PAYLOAD REDACTION SCOPE").font(.mono(11, .semibold)).foregroundStyle(p.mu)
                                Spacer()
                                Pill(.bad, "SECRET SHIELD ON · CLOUD REFUSED")
                            }
                            HStack(spacing: 8) {
                                infoCell("PAYLOAD SENT", "Name + Metadata only", .accent)
                                infoCell("EXCERPT CAP", "0 B (Strict default)", .good)
                                infoCell("HARD BLOCKLIST", ".env · .pem · .key · id_ed25519", .bad)
                            }
                            Text("Nestora never connects to cloud AI APIs and never downloads or runs models automatically. Optional local loopback servers are used only when explicitly enabled.")
                                .font(.ui(12)).foregroundStyle(p.t2)
                        }
                    }
                }
            }
        }
    }

    private func infoCell(_ label: String, _ value: String, _ tone: Tone) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.mono(10, .semibold)).foregroundStyle(p.mu)
            Text(value).font(.mono(11.8, .semibold)).foregroundStyle(p.tone(tone)).lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.sf.opacity(0.38)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(p.bd, lineWidth: 0.5))
    }

    private func budgetMeter(label: String, used: Int, cap: Int, unit: String, tone: Tone) -> some View {
        let ratio = cap > 0 ? min(1.0, Double(used) / Double(cap)) : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.mono(10, .semibold)).foregroundStyle(p.mu)
                Spacer()
                Text("\(Int((ratio * 100).rounded()))%").font(.mono(10.5, .semibold)).foregroundStyle(p.tone(tone))
            }
            Text("\(used) / \(cap) \(unit)").font(.mono(12, .semibold)).foregroundStyle(p.tx)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.sf).frame(height: 5)
                    Capsule().fill(p.tone(tone)).frame(width: max(4, g.size.width * CGFloat(ratio)), height: 5)
                }
            }.frame(height: 5)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.sf.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(p.bd, lineWidth: 0.5))
    }
}
