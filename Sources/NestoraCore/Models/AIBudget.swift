// Precision AI optimization: per-run and daily token/call budgets, SQLite content-hash cache, and confidence gating.
// Local-only by design: cloud endpoints are refused, and deterministic rules always provide a full zero-AI fallback.
import Foundation

public struct AIBudgetConfig: Equatable, Sendable {
    public var perRunTokens: Int = 15_000
    public var dailyTokens: Int = 100_000
    public var perRunCalls: Int = 50
    public var dailyCalls: Int = 300
    public var cacheEnabled: Bool = true
    public var confidenceThreshold: Double = 0.85
    public var minReviewConfidence: Double = 0.60
    public var autoApplyAboveThreshold: Bool = false

    public init(
        perRunTokens: Int = 15_000,
        dailyTokens: Int = 100_000,
        perRunCalls: Int = 50,
        dailyCalls: Int = 300,
        cacheEnabled: Bool = true,
        confidenceThreshold: Double = 0.85,
        minReviewConfidence: Double = 0.60,
        autoApplyAboveThreshold: Bool = false
    ) {
        self.perRunTokens = max(0, perRunTokens)
        self.dailyTokens = max(0, dailyTokens)
        self.perRunCalls = max(0, perRunCalls)
        self.dailyCalls = max(0, dailyCalls)
        self.cacheEnabled = cacheEnabled
        self.confidenceThreshold = max(0.0, min(1.0, confidenceThreshold))
        self.minReviewConfidence = max(0.0, min(self.confidenceThreshold, minReviewConfidence))
        self.autoApplyAboveThreshold = autoApplyAboveThreshold
    }

    public static func from(_ s: Settings) -> AIBudgetConfig {
        AIBudgetConfig(
            perRunTokens: s["ai.per_run_tokens"].int ?? 15_000,
            dailyTokens: s["ai.daily_tokens"].int ?? 100_000,
            perRunCalls: s["ai.per_run_calls"].int ?? 50,
            dailyCalls: s["ai.daily_calls"].int ?? 300,
            cacheEnabled: s["ai.cache_enabled"].flag ?? true,
            confidenceThreshold: s["ai.confidence_threshold"].num ?? 0.85,
            minReviewConfidence: s["ai.min_review_confidence"].num ?? 0.60,
            autoApplyAboveThreshold: s["ai.auto_apply_above_threshold"].flag ?? false
        )
    }
}

public struct AIBudgetSnapshot: Equatable, Sendable {
    public var date: String
    public var runTokens: Int
    public var runCalls: Int
    public var dailyTokens: Int
    public var dailyCalls: Int
    public var cacheHits: Int
    public var cacheMisses: Int
    public var tokensSaved: Int
    public var hitRate: Double {
        let total = cacheHits + cacheMisses
        return total == 0 ? 0 : Double(cacheHits) / Double(total)
    }
}

public final class AIBudgetManager: @unchecked Sendable {
    private let lock = NSLock()
    private let path: String
    public var config: AIBudgetConfig
    private var day: String
    private var runTokens = 0
    private var runCalls = 0
    private var dailyTokens = 0
    private var dailyCalls = 0
    private var cacheHits = 0
    private var cacheMisses = 0
    private var tokensSaved = 0

    public init(config: AIBudgetConfig = AIBudgetConfig(), path: String? = nil) {
        self.config = config
        self.path = path ?? (AppPaths.cache + "/ai-budget.json")
        self.day = stamp("yyyy-MM-dd")
        load()
    }

    private func rollDayLocked() {
        let today = stamp("yyyy-MM-dd")
        if today != day {
            day = today
            dailyTokens = 0
            dailyCalls = 0
        }
    }

    private func load() {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8), let j = try? JSON.parse(raw) else { return }
        lock.lock(); defer { lock.unlock() }
        let savedDay = j["date"].text
        if savedDay == day {
            dailyTokens = j["daily_tokens"].int ?? 0
            dailyCalls = j["daily_calls"].int ?? 0
        }
        tokensSaved = j["tokens_saved"].int ?? 0
        cacheHits = j["cache_hits"].int ?? 0
        cacheMisses = j["cache_misses"].int ?? 0
    }

    private func persistLocked() {
        let j: JSON = [
            "date": .string(day),
            "daily_tokens": .int(dailyTokens),
            "daily_calls": .int(dailyCalls),
            "cache_hits": .int(cacheHits),
            "cache_misses": .int(cacheMisses),
            "tokens_saved": .int(tokensSaved),
        ]
        try? FS.writePrivate(path, j.pretty)
    }

    public func beginRun() {
        lock.lock()
        rollDayLocked()
        runTokens = 0
        runCalls = 0
        lock.unlock()
    }

    public static func estimateTokens(_ text: String) -> Int {
        max(1, (text.utf8.count + 3) / 4)
    }

    public func canSpend(estimatedTokens: Int) -> (allowed: Bool, reason: String) {
        lock.lock(); defer { lock.unlock() }
        rollDayLocked()
        if config.perRunCalls > 0 && runCalls + 1 > config.perRunCalls {
            return (false, "Per-run AI call budget reached (\(runCalls)/\(config.perRunCalls)). Using deterministic rules.")
        }
        if config.dailyCalls > 0 && dailyCalls + 1 > config.dailyCalls {
            return (false, "Daily AI call budget reached (\(dailyCalls)/\(config.dailyCalls)). Using deterministic rules.")
        }
        if config.perRunTokens > 0 && runTokens + estimatedTokens > config.perRunTokens {
            return (false, "Per-run AI token budget reached (\(runTokens)/\(config.perRunTokens)). Using deterministic rules.")
        }
        if config.dailyTokens > 0 && dailyTokens + estimatedTokens > config.dailyTokens {
            return (false, "Daily AI token budget reached (\(dailyTokens)/\(config.dailyTokens)). Using deterministic rules.")
        }
        return (true, "")
    }

    public func recordCall(tokens: Int, calls: Int = 1) {
        lock.lock()
        rollDayLocked()
        runTokens += max(0, tokens)
        runCalls += max(0, calls)
        dailyTokens += max(0, tokens)
        dailyCalls += max(0, calls)
        persistLocked()
        lock.unlock()
    }

    public func recordCacheHit(savedTokens: Int) {
        lock.lock()
        cacheHits += 1
        tokensSaved += max(0, savedTokens)
        persistLocked()
        lock.unlock()
    }

    public func recordCacheMiss() {
        lock.lock()
        cacheMisses += 1
        persistLocked()
        lock.unlock()
    }

    public var snapshot: AIBudgetSnapshot {
        lock.lock(); defer { lock.unlock() }
        rollDayLocked()
        return AIBudgetSnapshot(
            date: day, runTokens: runTokens, runCalls: runCalls,
            dailyTokens: dailyTokens, dailyCalls: dailyCalls,
            cacheHits: cacheHits, cacheMisses: cacheMisses, tokensSaved: tokensSaved
        )
    }

    public func resetDaily() {
        lock.lock()
        day = stamp("yyyy-MM-dd")
        runTokens = 0; runCalls = 0; dailyTokens = 0; dailyCalls = 0
        persistLocked()
        lock.unlock()
    }
}

/// Persistent SQLite WAL content-hash cache for AI responses, keyed by content hash + prompt + model + strategy.
public final class AIResultCache: @unchecked Sendable {
    private let db: Database
    private let lock = NSLock()

    public init(_ path: String? = nil) throws {
        let p = path ?? (AppPaths.cache + "/ai-cache.sqlite")
        db = try Database(p)
        FS.chmod(p, 0o600)
        try db.run("CREATE TABLE IF NOT EXISTS ai_cache (k TEXT PRIMARY KEY, value TEXT, tokens INTEGER, used REAL)")
    }

    public static func key(contentHash: String, promptHash: String, model: String, strategy: String = "") -> String {
        Hash.sha256("ai1\0\(contentHash)\0\(promptHash)\0\(model)\0\(strategy)")
    }

    public func get(key: String) -> (value: JSON, tokens: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let row = try? db.run("SELECT value, tokens FROM ai_cache WHERE k = ?", [.text(key)]).first,
              let raw = row[0].string, let parsed = try? JSON.parse(raw) else { return nil }
        return (parsed, row[1].int)
    }

    public func put(key: String, value: JSON, tokens: Int) {
        lock.lock(); defer { lock.unlock() }
        _ = try? db.run("INSERT OR REPLACE INTO ai_cache (k, value, tokens, used) VALUES (?, ?, ?, ?)",
                    [.text(key), .text(value.canonical), .int(max(0, tokens)), .real(Date().timeIntervalSince1970)])
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return (try? db.run("SELECT COUNT(*) FROM ai_cache").first?[0].int) ?? 0
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        _ = try? db.run("DELETE FROM ai_cache")
    }
}

/// Confidence gating: auto-applies only above threshold when explicitly enabled; routes lower-confidence items to Review.
public struct ConfidenceGate: Equatable, Sendable {
    public enum Decision: String, Sendable { case autoApply, review, hold }
    public var autoApplyThreshold: Double
    public var minReviewThreshold: Double
    public var autoApplyEnabled: Bool

    public init(autoApplyThreshold: Double = 0.85, minReviewThreshold: Double = 0.60, autoApplyEnabled: Bool = false) {
        self.autoApplyThreshold = max(0, min(1, autoApplyThreshold))
        self.minReviewThreshold = max(0, min(self.autoApplyThreshold, minReviewThreshold))
        self.autoApplyEnabled = autoApplyEnabled
    }

    public init(config: AIBudgetConfig) {
        self.init(autoApplyThreshold: config.confidenceThreshold, minReviewThreshold: config.minReviewConfidence, autoApplyEnabled: config.autoApplyAboveThreshold)
    }

    public func evaluate(confidence: Double) -> Decision {
        if autoApplyEnabled && confidence >= autoApplyThreshold { return .autoApply }
        if confidence >= minReviewThreshold { return .review }
        return .hold
    }

    public func apply(to plan: ReviewPlan) -> (autoAccepted: Int, routedToReview: Int, held: Int) {
        var auto = 0, review = 0, held = 0
        for i in plan.items.indices {
            // Never auto-accept deletions or destructive actions
            if plan.items[i].deletes {
                if plan.items[i].status == .accepted { plan.items[i].status = .pending }
                review += 1
                continue
            }
            switch evaluate(confidence: plan.items[i].confidence) {
            case .autoApply:
                plan.items[i].status = .accepted
                auto += 1
            case .review:
                if plan.items[i].status != .rejected { plan.items[i].status = .pending }
                review += 1
            case .hold:
                plan.items[i].status = .pending
                held += 1
            }
        }
        return (auto, review, held)
    }
}
