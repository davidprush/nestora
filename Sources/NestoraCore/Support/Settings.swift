// Settings on disk. Nestora keeps its own file; caches and indexes live outside the folders it organises.
import Foundation

public enum AppPaths {
    static func base(_ env: String, _ fallback: String) -> String {
        let v = ProcessInfo.processInfo.environment[env] ?? ""
        return (v.isEmpty ? FS.home + "/" + fallback : v) + "/nestora"
    }
    public static var config: String { base("XDG_CONFIG_HOME", ".config") }
    public static var cache: String { base("XDG_CACHE_HOME", ".cache") }
    public static var settings: String { config + "/settings.json" }
}

public final class Settings: @unchecked Sendable {
    public static let defaults: JSON = [
        "theme": "system",
        "theme_system_moved": true,
        "llm": ["provider": "", "endpoint": "", "model": "", "context": 8192, "rules_only": true, "timeout": 120.0, "batch": 12, "ollama_url": "", "lmstudio_url": "", "lan_url": ""],
        "algorithm": "hybrid", "cluster": ["k": 0, "method": "kmeans", "embed_model": ""],
        "naming": ["preset": "keep"], "naming_per_strategy": true, "apply_mode": "copy", "dest": "",
        "scan": ["include_hidden": false, "extract": true, "ocr": false, "max_files": 200000, "workers": 0, "cache": true, "ignore": [], "depth": 0],
        "rules": [], "recent_folders": [], "sessions": [],
        "deep": ["endpoint": "http://127.0.0.1:11434", "chat_model": "", "vision_model": "", "embed_model": "", "ocr": "auto", "threshold": 0.7,
                 "vault": "", "batch": 4, "timeout": 300.0, "max_text": 1500, "clusters": 0, "use_rules": true, "num_ctx": 2048, "recycle_every": 25],
        "swap": ["enabled": true, "warn_mb": 512.0, "stop_mb": 1024.0],
        "tidy": ["rename_files": true, "rename_folders": true, "duplicates": true, "move_dates": true, "separator": "auto", "stray": false,
                 "stray_method": "names", "stray_threshold": 0.25, "titles": false, "depth": 0, "dup_folder": "_Duplicates", "identical": "consolidate",
                 "sensitive": true, "sensitive_ai": false, "sensitive_model": "", "sensitive_ai_other": false, "sensitive_ai_min": 0.8],
        "partition": ["mode": "both", "max_files": 50],
        "handoff": ["vault": "", "files_dir": "", "staging": "", "front_matter": false, "large_mb": 25.0],
        "protect": ["markers": [], "projects": true, "vaults": true, "bundles": true],
        "sbpara": ["path": "", "staging": "", "remote": "", "allow_ssh": false, "timeout": 300],
        "watch": false,
        "watch_debounce_s": 15.0,
        "conflict_policy": "prompt",
        "ai": [
            "per_run_tokens": 15000, "daily_tokens": 100000, "per_run_calls": 50, "daily_calls": 300,
            "cache_enabled": true, "confidence_threshold": 0.85, "min_review_confidence": 0.60,
            "auto_apply_above_threshold": false, "payload_scope": "name_meta", "excerpt_cap": 0,
            "stage1_model": "", "stage2_model": ""
        ],
    ]
    private let lock = NSLock()
    private var store: JSON
    public let path: String
    public private(set) var error = ""
    /// False when the settings file exists but could not be read. Such a file is never written over.
    public private(set) var readable = true
    public init(path: String? = nil) {
        self.path = path ?? AppPaths.settings
        store = Settings.defaults
        if FileManager.default.fileExists(atPath: self.path) {
            if let data = FileManager.default.contents(atPath: self.path), let text = String(data: data, encoding: .utf8),
               let raw = try? JSON.parse(text), raw.isObject {
                store = Settings.enforce(Settings.merge(Settings.defaults, raw))
                moveThemeOnce(raw)
            } else {
                readable = false
                error = "Settings could not be read, so the defaults are in use."
            }
        }
    }
    /// Update to the System default, done once: a saved HUDdy or HUDdy Slate moves to System, and the file remembers that it moved,
    /// so a HUDdy or HUDdy Slate chosen after the update stays. Saved Dark, Light and System stay as they were.
    private func moveThemeOnce(_ raw: JSON) {
        guard raw["theme_system_moved"].flag != true else { return }
        lock.lock()
        let saved = raw["theme"].str ?? "huddy"   // before this update the first theme was HUDdy
        if ["huddy", "huddy-slate"].contains(saved) { store["theme"] = "system" }
        store["theme_system_moved"] = true
        lock.unlock()
        save()
    }
    static func merge(_ base: JSON, _ over: JSON) -> JSON {
        guard case .object(var b) = base, case .object(let o) = over else { return base }
        for (k, v) in o {
            guard let cur = b[k] else { b[k] = v; continue }
            switch (cur, v) {
            case (.object, .object): b[k] = merge(cur, v)
            case (.string, .string), (.bool, .bool), (.int, .int), (.double, .double), (.array, .array): b[k] = v
            case (.double, .int(let i)): b[k] = .double(Double(i))
            default: break
            }
        }
        return .object(b)
    }
    private static let secretKeys: Set = ["api_key", "key", "token", "password", "secret"]
    private static func scrub(_ j: JSON) -> JSON {
        switch j {
        case .object(let o): return .object(o.filter { !secretKeys.contains($0.key.lowercased()) }.mapValues(scrub))
        case .array(let a): return .array(a.map(scrub))
        default: return j
        }
    }
    /// Permanent delete is never a saved default.
    private static func enforce(_ j: JSON) -> JSON {
        var j = j, tidy = j["tidy"]
        if !["consolidate", "trash"].contains(tidy["identical"].text) { tidy["identical"] = "consolidate"; j["tidy"] = tidy }
        return j
    }
    public subscript(_ dotted: String) -> JSON {
        lock.lock(); defer { lock.unlock() }
        return dotted.split(separator: ".").reduce(store) { $0[String($1)] }
    }
    public func set(_ dotted: String, _ v: JSON) {
        lock.lock()
        func put(_ j: JSON, _ keys: ArraySlice<String>) -> JSON {
            guard let k = keys.first else { return v }
            var j = j.isObject ? j : .object([:])
            j[k] = put(j[k], keys.dropFirst())
            return j
        }
        store = Settings.enforce(put(store, dotted.split(separator: ".").map(String.init)[...]))
        lock.unlock()
        save()
    }
    public func save() {
        guard readable else { return }   // an unreadable settings file stays byte-for-byte unchanged
        lock.lock(); let j = Settings.scrub(store); lock.unlock()
        do { try FS.writePrivate(path, j.pretty); error = "" } catch { self.error = "Settings could not be saved: \(describe(error))" }
    }
    public func reset() { readable = true; lock.lock(); store = Settings.defaults; lock.unlock(); save() }
    public func addRecent(_ folder: String, note: String = "") {
        if ["/private/var/folders", "/var/folders", "/tmp", "/private/tmp"].contains(where: { folder.isUnder($0) }) { return }
        let rest = self["recent_folders"].arr.filter { $0["path"].str != folder }
        set("recent_folders", .array([["path": .string(folder), "note": .string(note), "when": .string(stamp("yyyy-MM-dd"))]] + rest.prefix(11)))
    }
}
